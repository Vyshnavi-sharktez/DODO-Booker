import "@supabase/functions-js/edge-runtime.d.ts";
import { withSupabase } from "@supabase/server";
import type { SupabaseClient } from "@supabase/supabase-js";

// ── Types ─────────────────────────────────────────────────────────────────────

interface RequestBody {
  subscription_id?: string;
  payment_id?: string;
  vendor_id?: string;
}

type GatewayMode = "test" | "live";

interface PaymentRow {
  id: string;
  subscription_id: string;
  vendor_id: string;
  amount: number;
  status: string;
  gateway: string | null;
  gateway_order_id: string | null;
  gateway_mode: GatewayMode | null;
  created_at: string;
}

interface RazorpayCredentials {
  mode: GatewayMode;
  keyId: string;
  keySecret: string;
}

type CredentialLoadResult =
  | { ok: true; creds: RazorpayCredentials }
  | { ok: false; error: string };

const ORDER_REUSE_TTL_MS = 15 * 60 * 1000;

// ── Credential loading ────────────────────────────────────────────────────────

async function loadRazorpayCredentials(
  supabaseAdmin: SupabaseClient,
): Promise<CredentialLoadResult> {
  const { data: cfg } = await supabaseAdmin
    .from("payment_gateway_configs")
    .select("is_enabled, mode, public_key, test_public_key, live_public_key")
    .eq("gateway", "razorpay")
    .maybeSingle();

  if (cfg !== null) {
    if (!cfg.is_enabled) {
      return { ok: false, error: "Payment gateway is currently disabled." };
    }

    const mode: GatewayMode = cfg.mode === "live" ? "live" : "test";
    const expectedPrefix = `rzp_${mode}_`;

    const rawKeyId = mode === "live"
      ? (cfg.live_public_key || (cfg.public_key?.startsWith("rzp_live_") ? cfg.public_key : ""))
      : (cfg.test_public_key || (cfg.public_key?.startsWith("rzp_test_") ? cfg.public_key : ""));
    const keyId = (rawKeyId ?? "").trim();

    if (!keyId || !keyId.startsWith(expectedPrefix)) {
      return {
        ok: false,
        error: `Razorpay ${mode.toUpperCase()} API Key (${expectedPrefix}...) is not configured in the Admin Panel.`,
      };
    }

    const { data: modeSecret } = await supabaseAdmin.rpc(
      "get_gateway_secret_value",
      { p_gateway: "razorpay", p_secret_name: `${mode}_key_secret` },
    );
    if (modeSecret && String(modeSecret).trim() !== "") {
      return {
        ok: true,
        creds: { mode, keyId, keySecret: String(modeSecret).trim() },
      };
    }

    const { data: legacySecret } = await supabaseAdmin.rpc(
      "get_gateway_secret_value",
      { p_gateway: "razorpay", p_secret_name: "key_secret" },
    );
    if (legacySecret && String(legacySecret).trim() !== "") {
      return {
        ok: true,
        creds: { mode, keyId, keySecret: String(legacySecret).trim() },
      };
    }

    return {
      ok: false,
      error: `Razorpay ${mode.toUpperCase()} API Secret is not configured in the Admin Panel.`,
    };
  }

  const envKeyId = Deno.env.get("RAZORPAY_KEY_ID")?.trim();
  const envKeySecret = Deno.env.get("RAZORPAY_KEY_SECRET")?.trim();
  if (envKeyId && envKeySecret) {
    const mode: GatewayMode = envKeyId.startsWith("rzp_live_") ? "live" : "test";
    return {
      ok: true,
      creds: { mode, keyId: envKeyId, keySecret: envKeySecret },
    };
  }

  return { ok: false, error: "Payment gateway is not configured." };
}

// ── Razorpay Orders API ───────────────────────────────────────────────────────

async function createRazorpayOrder(
  keyId: string,
  keySecret: string,
  amountPaise: number,
  receipt: string,
): Promise<{ id: string; amount: number; currency: string }> {
  const credentials = btoa(`${keyId}:${keySecret}`);

  const res = await fetch("https://api.razorpay.com/v1/orders", {
    method: "POST",
    headers: {
      "Authorization": `Basic ${credentials}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ amount: amountPaise, currency: "INR", receipt }),
  });

  if (!res.ok) {
    const body = await res.text();
    throw new Error(`Razorpay API error ${res.status}: ${body}`);
  }

  return res.json() as Promise<{ id: string; amount: number; currency: string }>;
}

// ── Handler ───────────────────────────────────────────────────────────────────

export default {
  fetch: withSupabase({ auth: ["publishable", "secret"] }, async (req, ctx) => {
    let body: RequestBody;
    try {
      body = await req.json() as RequestBody;
    } catch {
      return Response.json({ error: "Invalid JSON body." }, { status: 400 });
    }

    const { subscription_id, payment_id, vendor_id } = body;

    if (!subscription_id || typeof subscription_id !== "string" || subscription_id.trim() === "") {
      return Response.json({ error: "subscription_id is required." }, { status: 400 });
    }
    if (!payment_id || typeof payment_id !== "string" || payment_id.trim() === "") {
      return Response.json({ error: "payment_id is required." }, { status: 400 });
    }
    if (!vendor_id || typeof vendor_id !== "string" || vendor_id.trim() === "") {
      return Response.json({ error: "vendor_id is required." }, { status: 400 });
    }

    // ── Fetch payment row ─────────────────────────────────────────────────────
    const { data: payment, error: paymentError } = await ctx.supabaseAdmin
      .from("vendor_subscription_payments")
      .select("id, subscription_id, vendor_id, amount, status, gateway, gateway_order_id, gateway_mode, created_at")
      .eq("id", payment_id)
      .single<PaymentRow>();

    if (paymentError || !payment) {
      return Response.json({ error: "Payment record not found." }, { status: 404 });
    }

    if (payment.vendor_id !== vendor_id) {
      return Response.json(
        { error: "vendor_id does not match the payment record." },
        { status: 422 },
      );
    }
    if (payment.subscription_id !== subscription_id) {
      return Response.json(
        { error: "subscription_id does not match the payment record." },
        { status: 422 },
      );
    }

    if (payment.status === "paid") {
      return Response.json(
        { error: "This subscription has already been paid." },
        { status: 409 },
      );
    }
    if (payment.status === "failed") {
      return Response.json(
        { error: "This payment attempt has failed. Please go back and start a new payment." },
        { status: 409 },
      );
    }
    if (payment.status !== "pending") {
      return Response.json(
        { error: `Payment is in unexpected status '${payment.status}'.` },
        { status: 422 },
      );
    }

    if (!payment.amount || payment.amount <= 0) {
      return Response.json({ error: "Payment amount must be greater than zero." }, { status: 422 });
    }

    const amountPaise = Math.round(payment.amount * 100);
    if (amountPaise < 100) {
      return Response.json({ error: "Minimum payment amount is ₹1.00." }, { status: 422 });
    }

    // ── Load Razorpay credentials ─────────────────────────────────────────────
    const credResult = await loadRazorpayCredentials(ctx.supabaseAdmin);
    if (!credResult.ok) {
      return Response.json(
        { error: credResult.error },
        { status: 503 },
      );
    }
    const { creds } = credResult;

    // ── Idempotency: reuse an existing pending order only if same mode & fresh
    const timestampStr = payment.created_at;
    const ageMs = Date.now() - new Date(timestampStr).getTime();
    const isFresh = isFinite(ageMs) && ageMs >= 0 && ageMs < ORDER_REUSE_TTL_MS;

    if (
      payment.gateway_order_id &&
      payment.gateway === "razorpay" &&
      payment.gateway_mode === creds.mode &&
      isFresh
    ) {
      return Response.json({
        key_id: creds.keyId,
        order_id: payment.gateway_order_id,
        amount_paise: amountPaise,
        currency: "INR",
        mode: creds.mode,
      });
    }

    // ── Create Razorpay order ─────────────────────────────────────────────────
    let razorpayOrder: { id: string; amount: number; currency: string };
    try {
      razorpayOrder = await createRazorpayOrder(
        creds.keyId,
        creds.keySecret,
        amountPaise,
        `sp_${payment_id}`,
      );
    } catch (err) {
      const errMsg = err instanceof Error ? err.message : "Razorpay order creation failed.";
      console.error(`[create-subscription-order] Razorpay API error (mode=${creds.mode}):`, errMsg);
      await ctx.supabaseAdmin
        .from("vendor_subscription_payments")
        .update({
          status: "failed",
          failure_reason: errMsg,
          gateway_response: { error: String(err) },
        })
        .eq("id", payment_id);

      const isAuthError = errMsg.includes("401");
      return Response.json(
        {
          error: isAuthError
            ? `Razorpay ${creds.mode.toUpperCase()} authentication failed. Please verify the ${creds.mode.toUpperCase()} API Key and API Secret in the Admin Panel.`
            : "Failed to create payment order. Please try again.",
        },
        { status: 502 },
      );
    }

    // ── Persist gateway order ID & gateway_mode ───────────────────────────────
    const { error: updateError } = await ctx.supabaseAdmin
      .from("vendor_subscription_payments")
      .update({
        gateway: "razorpay",
        gateway_mode: creds.mode,
        gateway_order_id: razorpayOrder.id,
        gateway_response: razorpayOrder as unknown as Record<string, unknown>,
      })
      .eq("id", payment_id);

    if (updateError) {
      return Response.json(
        { error: "Order created but failed to save. Contact support with payment ID." },
        { status: 500 },
      );
    }

    return Response.json({
      key_id: creds.keyId,
      order_id: razorpayOrder.id,
      amount_paise: razorpayOrder.amount,
      currency: "INR",
      mode: creds.mode,
    });
  }),
};
