import "@supabase/functions-js/edge-runtime.d.ts";
import { withSupabase } from "@supabase/server";
import type { SupabaseClient } from "@supabase/supabase-js";

// ── Types ─────────────────────────────────────────────────────────────────────

interface RequestBody {
  transaction_id?: string;
}

interface BeginProcessingPayload {
  transaction_id: string;
  refund_request_id: string;
  amount_paise: number;
  gateway_payment_id: string;
  gateway_mode?: "test" | "live" | null;
}

interface RazorpayRefundEntity {
  id: string;
  entity: string;
  amount: number;
  currency: string;
  payment_id: string;
  status: string;
  receipt: string | null;
  speed_processed: string;
  created_at: number;
  [key: string]: unknown;
}

interface RazorpayErrorBody {
  error?: {
    code: string;
    description: string;
    source?: string;
    step?: string;
    reason?: string;
    [key: string]: unknown;
  };
}

const DEFINITIVE_RAZORPAY_REASONS = new Set([
  "payment_not_captured",
  "refund_amount_exceeds_payment_amount",
  "already_refunded",
  "invalid_payment_id",
]);

// ── Credential loading ────────────────────────────────────────────────────────
// Loads Razorpay credentials matching the original payment's gateway_mode
// (falling back to payment_gateway_configs.mode if gateway_mode is null on
// legacy rows).

async function loadRazorpayCredentials(
  supabaseAdmin: SupabaseClient,
  preferredMode?: "test" | "live" | null,
): Promise<{ keyId: string; keySecret: string } | null> {
  const { data: cfg } = await supabaseAdmin
    .from("payment_gateway_configs")
    .select("is_enabled, mode, public_key, test_public_key, live_public_key")
    .eq("gateway", "razorpay")
    .maybeSingle();

  if (cfg !== null) {
    if (!cfg.is_enabled) return null;

    const mode: "test" | "live" = preferredMode ?? (cfg.mode === "live" ? "live" : "test");
    const rawKeyId = mode === "live"
      ? (cfg.live_public_key || (cfg.public_key?.startsWith("rzp_live_") ? cfg.public_key : ""))
      : (cfg.test_public_key || (cfg.public_key?.startsWith("rzp_test_") ? cfg.public_key : ""));
    const keyId = (rawKeyId ?? "").trim();

    if (keyId) {
      const { data: modeSecret } = await supabaseAdmin.rpc(
        "get_gateway_secret_value",
        { p_gateway: "razorpay", p_secret_name: `${mode}_key_secret` },
      );
      if (modeSecret && String(modeSecret).trim() !== "") {
        return { keyId, keySecret: String(modeSecret).trim() };
      }

      const { data: legacySecret } = await supabaseAdmin.rpc(
        "get_gateway_secret_value",
        { p_gateway: "razorpay", p_secret_name: "key_secret" },
      );
      if (legacySecret && String(legacySecret).trim() !== "") {
        return { keyId, keySecret: String(legacySecret).trim() };
      }
    }
  }

  const envKeyId = Deno.env.get("RAZORPAY_KEY_ID")?.trim();
  const envKeySecret = Deno.env.get("RAZORPAY_KEY_SECRET")?.trim();
  if (envKeyId && envKeySecret) return { keyId: envKeyId, keySecret: envKeySecret };

  return null;
}

// ── Razorpay Refunds API call ─────────────────────────────────────────────────

async function callRazorpayRefundApi(
  keyId: string,
  keySecret: string,
  gatewayPaymentId: string,
  amountPaise: number,
  idempotencyKey: string,
): Promise<
  | { ok: true; refund: RazorpayRefundEntity }
  | { ok: false; definitive: boolean; code: string; description: string }
> {
  const credentials = btoa(`${keyId}:${keySecret}`);
  const receiptRef = idempotencyKey.replace(/-/g, "").slice(0, 40);

  let res: Response;
  try {
    res = await fetch(
      `https://api.razorpay.com/v1/payments/${gatewayPaymentId}/refund`,
      {
        method: "POST",
        headers: {
          "Authorization": `Basic ${credentials}`,
          "Content-Type": "application/json",
          "X-Idempotency-Key": idempotencyKey,
        },
        body: JSON.stringify({
          amount: amountPaise,
          speed: "normal",
          receipt: receiptRef,
          notes: { dodo_transaction_id: idempotencyKey },
        }),
      },
    );
  } catch (networkErr) {
    return {
      ok: false,
      definitive: false,
      code: "NETWORK_ERROR",
      description: networkErr instanceof Error
        ? networkErr.message
        : "Network error contacting Razorpay",
    };
  }

  if (res.ok) {
    const refund = await res.json() as RazorpayRefundEntity;
    return { ok: true, refund };
  }

  let errBody: RazorpayErrorBody | null = null;
  try {
    errBody = await res.json() as RazorpayErrorBody;
  } catch { /* ignore non-JSON error body */ }

  const code = errBody?.error?.code ?? `HTTP_${res.status}`;
  const description = errBody?.error?.description ?? `HTTP ${res.status}`;
  const reason = errBody?.error?.reason;

  const isDefinitive =
    (res.status >= 400 && res.status < 500) ||
    (reason != null && DEFINITIVE_RAZORPAY_REASONS.has(reason));

  return { ok: false, definitive: isDefinitive, code, description };
}

// ── Handler ───────────────────────────────────────────────────────────────────

export default {
  fetch: withSupabase({ auth: ["user", "secret"] }, async (req, ctx) => {
    if (req.method !== "POST") {
      return new Response(null, { status: 405 });
    }

    let body: RequestBody;
    try {
      body = await req.json() as RequestBody;
    } catch {
      return Response.json({ error: "Invalid JSON body." }, { status: 400 });
    }

    const { transaction_id } = body;
    if (
      !transaction_id ||
      typeof transaction_id !== "string" ||
      transaction_id.trim() === ""
    ) {
      return Response.json({ error: "transaction_id is required." }, { status: 400 });
    }

    // ── Pre-check gateway enabled before locking the refund transaction ─────
    const preCheckCreds = await loadRazorpayCredentials(ctx.supabaseAdmin);
    if (!preCheckCreds) {
      return Response.json(
        { error: "Payment gateway is not configured or disabled." },
        { status: 503 },
      );
    }

    // ── Atomically verify admin + lock transaction + get payment context ────
    const { data: payload, error: beginError } = await ctx.supabase.rpc(
      "admin_begin_razorpay_refund_processing",
      { p_transaction_id: transaction_id },
    );

    if (beginError) {
      if (beginError.code === "42501") {
        return Response.json(
          { error: "Not authorised: caller is not an active admin." },
          { status: 403 },
        );
      }
      if (beginError.code === "P0002") {
        return Response.json({ error: beginError.message }, { status: 404 });
      }
      return Response.json({ error: beginError.message }, { status: 409 });
    }

    if (!payload) {
      return Response.json(
        { error: "No data returned from begin_processing RPC." },
        { status: 500 },
      );
    }

    const { amount_paise, gateway_payment_id, gateway_mode } =
      payload as unknown as BeginProcessingPayload;

    const creds =
      (gateway_mode
        ? await loadRazorpayCredentials(ctx.supabaseAdmin, gateway_mode)
        : null) ?? preCheckCreds;

    // ── Call Razorpay Refunds API ────────────────────────────────────────────
    const razorpayResult = await callRazorpayRefundApi(
      creds.keyId,
      creds.keySecret,
      gateway_payment_id,
      amount_paise,
      transaction_id,
    );

    if (razorpayResult.ok) {
      const razorpayRefundStatus = razorpayResult.refund.status;

      if (razorpayRefundStatus === "processed") {
        const { error: completeError } = await ctx.supabase.rpc(
          "admin_mark_refund_transaction_complete",
          {
            p_transaction_id: transaction_id,
            p_gateway_refund_id: razorpayResult.refund.id,
            p_gateway_response: razorpayResult.refund,
          },
        );

        if (completeError) {
          console.error(
            `[process-razorpay-refund] CRITICAL: Razorpay refund ` +
              `${razorpayResult.refund.id} processed for transaction ` +
              `${transaction_id} but admin_mark_refund_transaction_complete ` +
              `failed: ${completeError.message}`,
          );
          return Response.json(
            {
              error:
                "Razorpay confirmed the refund but our record update failed. " +
                `Razorpay refund ID: ${razorpayResult.refund.id}. ` +
                "Use 'Mark Complete' in the UI with this ID to reconcile.",
              gateway_refund_id: razorpayResult.refund.id,
            },
            { status: 500 },
          );
        }

        return Response.json({
          success: true,
          gateway_refund_id: razorpayResult.refund.id,
          razorpay_status: razorpayRefundStatus,
        });
      }

      const { error: storeError } = await ctx.supabaseAdmin
        .from("refund_transactions")
        .update({
          gateway_refund_id: razorpayResult.refund.id,
          gateway_response: razorpayResult.refund,
        })
        .eq("id", transaction_id)
        .eq("status", "processing");

      if (storeError) {
        console.warn(
          `[process-razorpay-refund] Could not store gateway_refund_id ` +
            `for pending refund on transaction ${transaction_id}: ` +
            storeError.message,
        );
      }

      return Response.json(
        {
          pending: true,
          message:
            "Razorpay has queued the refund. The transaction will be marked " +
            "complete automatically once Razorpay processes it " +
            "(typically 5–7 business days for normal-speed refunds).",
          gateway_refund_id: razorpayResult.refund.id,
          razorpay_status: razorpayRefundStatus,
        },
        { status: 202 },
      );
    }

    const { definitive, code, description } = razorpayResult;

    if (definitive) {
      const { error: failedError } = await ctx.supabase.rpc(
        "admin_mark_refund_transaction_failed",
        {
          p_transaction_id: transaction_id,
          p_failure_reason: `${code}: ${description}`,
          p_gateway_response: { error_code: code, error_description: description },
        },
      );

      if (failedError) {
        console.error(
          `[process-razorpay-refund] Failed to mark transaction ` +
            `${transaction_id} as failed after Razorpay rejection: ` +
            failedError.message,
        );
      }

      return Response.json(
        { error: `Razorpay rejected the refund: ${description}` },
        { status: 422 },
      );
    }

    console.warn(
      `[process-razorpay-refund] Uncertain outcome for transaction ` +
        `${transaction_id}: ${code}: ${description}`,
    );

    return Response.json(
      {
        uncertain: true,
        message:
          "The Razorpay API did not return a clear response. " +
          "The transaction is now in 'processing' state. " +
          "Check the Razorpay dashboard for the original payment and " +
          "mark this transaction complete or failed manually.",
        error_code: code,
      },
      { status: 202 },
    );
  }),
};
