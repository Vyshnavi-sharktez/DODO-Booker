import "@supabase/functions-js/edge-runtime.d.ts";
import { withSupabase } from "@supabase/server";
import type { SupabaseClient } from "@supabase/supabase-js";

// ── Types ─────────────────────────────────────────────────────────────────────

interface RequestBody {
  booking_id?: string;
}

interface Booking {
  id: string;
  total_amount: number;
  payment_method: string;
  payment_status: string;
}

interface RazorpayOrderResponse {
  id: string;
  amount: number;
  currency: string;
  receipt: string;
  status: string;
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

// Order reuse freshness window: 15 minutes.
const ORDER_REUSE_TTL_MS = 15 * 60 * 1000;

// ── Credential loading ────────────────────────────────────────────────────────
// Strictly resolves credentials for the active mode ('test' | 'live') selected
// in payment_gateway_configs:
//   - Live mode requires a 'rzp_live_...' public key and 'live_key_secret'
//     (falling back to legacy 'key_secret' only if no mode-specific secret exists).
//   - Test mode requires a 'rzp_test_...' public key and 'test_key_secret'
//     (falling back to legacy 'key_secret' if not yet migrated).
//   - Never mixes a Test public key with Live mode or vice versa.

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

    // 1. Mode-specific Vault secret ('live_key_secret' or 'test_key_secret')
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

    // 2. Legacy single-slot Vault secret ('key_secret') fallback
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

  // ── Environment variable fallback (only when no payment_gateway_configs row exists)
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
    body: JSON.stringify({
      amount: amountPaise,
      currency: "INR",
      receipt,
    }),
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

    const { booking_id } = body;

    if (!booking_id || typeof booking_id !== "string" || booking_id.trim() === "") {
      return Response.json({ error: "booking_id is required." }, { status: 400 });
    }

    // ── Fetch booking (server-side; never trust client for amount) ──────────
    const { data: booking, error: bookingError } = await ctx.supabaseAdmin
      .from("bookings")
      .select("id, total_amount, payment_method, payment_status")
      .eq("id", booking_id)
      .single<Booking>();

    if (bookingError || !booking) {
      return Response.json({ error: "Booking not found." }, { status: 404 });
    }

    if (booking.payment_method !== "online" && booking.payment_method !== "razorpay") {
      return Response.json(
        { error: "This booking is not configured for Razorpay payment." },
        { status: 422 },
      );
    }

    if (booking.payment_status === "success") {
      return Response.json(
        { error: "This booking has already been paid." },
        { status: 409 },
      );
    }

    // ── Load Razorpay credentials for the active mode ───────────────────────
    const credResult = await loadRazorpayCredentials(ctx.supabaseAdmin);
    if (!credResult.ok) {
      return Response.json(
        { error: credResult.error },
        { status: 503 },
      );
    }
    const { creds } = credResult;

    // ── Idempotency: reuse an existing pending order only if same mode & fresh
    const { data: pendingRows, error: reusableError } = await ctx.supabaseAdmin
      .from("booking_payments")
      .select("id, gateway_order_id, gateway_mode, amount, currency, created_at")
      .eq("booking_id", booking_id)
      .eq("gateway", "razorpay")
      .eq("status", "pending")
      .not("gateway_order_id", "is", null)
      .order("attempt_number", { ascending: false });

    if (reusableError) {
      return Response.json(
        { error: "Failed to check for existing payment order." },
        { status: 500 },
      );
    }

    if (pendingRows && pendingRows.length > 0) {
      const now = Date.now();
      const staleIds: string[] = [];
      let reusableOrder: {
        id: string;
        gateway_order_id: string;
        amount: number;
        currency: string;
      } | null = null;

      for (const row of pendingRows as Array<{
        id: string;
        gateway_order_id: string;
        gateway_mode: string | null;
        amount: number;
        currency: string;
        created_at: string;
      }>) {
        const ageMs = now - new Date(row.created_at).getTime();
        const sameMode = row.gateway_mode === creds.mode;
        const isFresh = isFinite(ageMs) && ageMs >= 0 && ageMs < ORDER_REUSE_TTL_MS;

        if (!reusableOrder && sameMode && isFresh) {
          reusableOrder = row;
        } else {
          staleIds.push(row.id);
        }
      }

      if (staleIds.length > 0) {
        await ctx.supabaseAdmin
          .from("booking_payments")
          .update({
            status: "cancelled",
            failure_reason: "Superseded by new payment attempt or mode switch",
          })
          .in("id", staleIds);
      }

      if (reusableOrder) {
        return Response.json({
          key_id: creds.keyId,
          order_id: reusableOrder.gateway_order_id,
          amount: Math.round(reusableOrder.amount * 100),
          currency: reusableOrder.currency,
          mode: creds.mode,
        });
      }
    }

    // ── Resolve next attempt_number ─────────────────────────────────────────
    const { data: existingAttempts, error: attemptsError } = await ctx.supabaseAdmin
      .from("booking_payments")
      .select("attempt_number")
      .eq("booking_id", booking_id)
      .order("attempt_number", { ascending: false })
      .limit(1);

    if (attemptsError) {
      return Response.json(
        { error: "Failed to resolve payment attempt number." },
        { status: 500 },
      );
    }

    const lastAttempt = existingAttempts?.[0]?.attempt_number ?? 0;
    const attemptNumber = (lastAttempt as number) + 1;
    const amountPaise = Math.round(booking.total_amount * 100);

    // ── Insert booking_payments row (status = pending, gateway_mode = active)
    const { data: paymentRow, error: insertError } = await ctx.supabaseAdmin
      .from("booking_payments")
      .insert({
        booking_id,
        gateway: "razorpay",
        gateway_mode: creds.mode,
        amount: booking.total_amount,
        currency: "INR",
        status: "pending",
        attempt_number: attemptNumber,
      })
      .select("id")
      .single<{ id: string }>();

    if (insertError || !paymentRow) {
      return Response.json(
        { error: "Failed to create payment record." },
        { status: 500 },
      );
    }

    // ── Create order with Razorpay ──────────────────────────────────────────
    let razorpayOrder: RazorpayOrderResponse;
    try {
      razorpayOrder = await createRazorpayOrder(
        creds.keyId,
        creds.keySecret,
        amountPaise,
        `bp_${paymentRow.id}`,
      );
    } catch (err) {
      const errMsg = err instanceof Error ? err.message : "Razorpay order creation failed.";
      console.error(`[create-razorpay-order] Razorpay API error (mode=${creds.mode}):`, errMsg);
      await ctx.supabaseAdmin
        .from("booking_payments")
        .update({
          status: "failed",
          failure_reason: errMsg,
          gateway_response: { error: String(err) },
        })
        .eq("id", paymentRow.id);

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

    // ── Persist gateway_order_id and raw gateway response ───────────────────
    const { error: updateError } = await ctx.supabaseAdmin
      .from("booking_payments")
      .update({
        gateway_order_id: razorpayOrder.id,
        gateway_response: razorpayOrder as unknown as Record<string, unknown>,
      })
      .eq("id", paymentRow.id);

    if (updateError) {
      return Response.json(
        { error: "Order created but failed to save. Contact support with booking ID." },
        { status: 500 },
      );
    }

    return Response.json({
      key_id: creds.keyId,
      order_id: razorpayOrder.id,
      amount: razorpayOrder.amount,
      currency: "INR",
      mode: creds.mode,
    });
  }),
};
