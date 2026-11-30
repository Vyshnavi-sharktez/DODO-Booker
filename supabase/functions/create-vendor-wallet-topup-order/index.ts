import "@supabase/functions-js/edge-runtime.d.ts";
import { withSupabase } from "@supabase/server";
import type { SupabaseClient } from "@supabase/supabase-js";

// ── Types ─────────────────────────────────────────────────────────────────────

interface RequestBody {
  vendor_id?: string;
  amount?: number; // rupees (e.g. 500.00); converted to paise server-side
}

type GatewayMode = "test" | "live";

interface RazorpayCredentials {
  mode: GatewayMode;
  keyId: string;
  keySecret: string;
}

type CredentialLoadResult =
  | { ok: true; creds: RazorpayCredentials }
  | { ok: false; error: string };

interface RazorpayOrderResponse {
  id: string;
  amount: number;
  currency: string;
  receipt: string;
  status: string;
}

// Order reuse freshness window: 15 minutes.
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
): Promise<RazorpayOrderResponse> {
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

  return res.json() as Promise<RazorpayOrderResponse>;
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

    const { vendor_id, amount } = body;

    if (!vendor_id || typeof vendor_id !== "string" || vendor_id.trim() === "") {
      return Response.json({ error: "vendor_id is required." }, { status: 400 });
    }
    if (typeof amount !== "number" || !isFinite(amount) || amount <= 0) {
      return Response.json(
        { error: "amount must be a positive number (rupees)." },
        { status: 400 },
      );
    }

    const amountRupees = Math.round(amount * 100) / 100;
    const amountPaise = Math.round(amountRupees * 100);

    if (amountPaise < 100) {
      return Response.json(
        { error: "Minimum top-up amount is ₹1.00." },
        { status: 422 },
      );
    }

    // ── Validate vendor exists and is active ──────────────────────────────
    const { data: vendor, error: vendorError } = await ctx.supabaseAdmin
      .from("vendors")
      .select("id, is_active")
      .eq("id", vendor_id)
      .single<{ id: string; is_active: boolean }>();

    if (vendorError || !vendor) {
      return Response.json({ error: "Vendor not found." }, { status: 404 });
    }

    if (!vendor.is_active) {
      return Response.json(
        { error: "Your account has been deactivated. Please contact DODO support." },
        { status: 403 },
      );
    }

    // ── Load Razorpay credentials ─────────────────────────────────────────
    const credResult = await loadRazorpayCredentials(ctx.supabaseAdmin);
    if (!credResult.ok) {
      return Response.json(
        { error: credResult.error },
        { status: 503 },
      );
    }
    const { creds } = credResult;

    // ── Idempotency: reuse only a fresh pending order in the SAME mode ────
    const { data: pendingRows } = await ctx.supabaseAdmin
      .from("vendor_wallet_topup_attempts")
      .select("id, gateway_order_id, gateway_mode, amount, created_at")
      .eq("vendor_id", vendor_id)
      .eq("status", "pending")
      .not("gateway_order_id", "is", null)
      .order("created_at", { ascending: false });

    if (pendingRows && pendingRows.length > 0) {
      const now = Date.now();
      const staleIds: string[] = [];
      let reusableAttempt: {
        id: string;
        gateway_order_id: string;
        amount: number;
      } | null = null;

      for (const row of pendingRows as Array<{
        id: string;
        gateway_order_id: string;
        gateway_mode: string | null;
        amount: number;
        created_at: string;
      }>) {
        const ageMs = now - new Date(row.created_at).getTime();
        const sameMode = row.gateway_mode === creds.mode;
        const sameAmount = Number(row.amount) === amountRupees;
        const isFresh = isFinite(ageMs) && ageMs >= 0 && ageMs < ORDER_REUSE_TTL_MS;

        if (!reusableAttempt && sameMode && sameAmount && isFresh) {
          reusableAttempt = row;
        } else {
          staleIds.push(row.id);
        }
      }

      if (staleIds.length > 0) {
        await ctx.supabaseAdmin
          .from("vendor_wallet_topup_attempts")
          .update({
            status: "cancelled",
            failure_reason: "Superseded by new top-up attempt or mode switch",
            updated_at: new Date().toISOString(),
          })
          .in("id", staleIds);
      }

      if (reusableAttempt) {
        return Response.json({
          attempt_id: reusableAttempt.id,
          key_id: creds.keyId,
          order_id: reusableAttempt.gateway_order_id,
          amount_paise: amountPaise,
          currency: "INR",
          mode: creds.mode,
        });
      }
    }

    // ── Insert pending attempt row ─────────────────────────────────────────
    const { data: attemptRow, error: insertError } = await ctx.supabaseAdmin
      .from("vendor_wallet_topup_attempts")
      .insert({
        vendor_id,
        amount: amountRupees,
        gateway: "razorpay",
        gateway_mode: creds.mode,
        status: "pending",
      })
      .select("id")
      .single<{ id: string }>();

    if (insertError || !attemptRow) {
      return Response.json(
        { error: "Failed to create top-up attempt record." },
        { status: 500 },
      );
    }

    // ── Create Razorpay order ─────────────────────────────────────────────
    let razorpayOrder: RazorpayOrderResponse;
    try {
      razorpayOrder = await createRazorpayOrder(
        creds.keyId,
        creds.keySecret,
        amountPaise,
        `vwt_${attemptRow.id}`,
      );
    } catch (err) {
      const errMsg = err instanceof Error ? err.message : "Razorpay order creation failed.";
      await ctx.supabaseAdmin
        .from("vendor_wallet_topup_attempts")
        .update({
          status: "failed",
          failure_reason: errMsg,
          gateway_response: { error: String(err) },
        })
        .eq("id", attemptRow.id);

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

    // ── Persist gateway_order_id ───────────────────────────────────────────
    const { error: updateError } = await ctx.supabaseAdmin
      .from("vendor_wallet_topup_attempts")
      .update({
        gateway_order_id: razorpayOrder.id,
        gateway_response: razorpayOrder as unknown as Record<string, unknown>,
      })
      .eq("id", attemptRow.id);

    if (updateError) {
      return Response.json(
        {
          error:
            "Order created but failed to save. Contact support with vendor ID.",
        },
        { status: 500 },
      );
    }

    return Response.json({
      attempt_id: attemptRow.id,
      key_id: creds.keyId,
      order_id: razorpayOrder.id,
      amount_paise: razorpayOrder.amount,
      currency: "INR",
      mode: creds.mode,
    });
  }),
};
