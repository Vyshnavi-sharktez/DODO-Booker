import "@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "@supabase/supabase-js";
import type { SupabaseClient } from "@supabase/supabase-js";

// ── Types ─────────────────────────────────────────────────────────────────────

interface RazorpayPaymentEntity {
  id: string;
  order_id: string;
  error_description?: string;
  error_code?: string;
  [key: string]: unknown;
}

interface RazorpayRefundEntity {
  id: string;          // rfnd_XXXXX
  entity: string;
  amount: number;      // paise
  currency: string;
  payment_id: string;  // pay_XXXXX that was refunded
  status: string;      // "processed" | "failed"
  notes: Record<string, string> | null;
  receipt: string | null;
  [key: string]: unknown;
}

interface RazorpayWebhookPayload {
  event: string;
  payload: {
    payment?: { entity: RazorpayPaymentEntity };
    refund?:  { entity: RazorpayRefundEntity };
  };
}

interface SubscriptionRow {
  id: string;
  vendor_id: string;
  plan_id: string | null;
  catalog_node_id: string | null;
  status: string;
  plan_duration_days: number | null;
}

// ── Credential loading ────────────────────────────────────────────────────────
// Loads all configured webhook secrets (live, test, legacy Vault, and env var)
// ordered by the currently active gateway mode first. Checking all configured
// secrets guarantees that in-flight webhooks or test deliveries still verify
// cleanly across a Test ↔ Live mode switch.

async function loadCandidateWebhookSecrets(
  supabaseAdmin: SupabaseClient,
): Promise<string[]> {
  const { data: cfg } = await supabaseAdmin
    .from("payment_gateway_configs")
    .select("mode")
    .eq("gateway", "razorpay")
    .maybeSingle();

  const primaryMode: "test" | "live" = cfg?.mode === "live" ? "live" : "test";
  const secondaryMode: "test" | "live" = primaryMode === "live" ? "test" : "live";

  const secretNames = [
    `${primaryMode}_webhook_secret`,
    "webhook_secret",
    `${secondaryMode}_webhook_secret`,
  ];

  const secrets: string[] = [];
  for (const name of secretNames) {
    const { data: vaultSecret } = await supabaseAdmin.rpc(
      "get_gateway_secret_value",
      {
        p_gateway: "razorpay",
        p_secret_name: name,
      },
    );
    if (
      vaultSecret &&
      typeof vaultSecret === "string" &&
      vaultSecret.trim() !== "" &&
      !secrets.includes(vaultSecret.trim())
    ) {
      secrets.push(vaultSecret.trim());
    }
  }

  const envSecret = Deno.env.get("RAZORPAY_WEBHOOK_SECRET")?.trim();
  if (envSecret && !secrets.includes(envSecret)) {
    secrets.push(envSecret);
  }

  return secrets;
}

// ── HMAC-SHA256 webhook signature verification ────────────────────────────────

export async function verifyWebhookSignature(
  rawBody: ArrayBuffer,
  signature: string,
  secret: string,
): Promise<boolean> {
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );

  const signatureBuffer = await crypto.subtle.sign("HMAC", key, rawBody);

  const computed = Array.from(new Uint8Array(signatureBuffer))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");

  if (computed.length !== signature.length) return false;
  let diff = 0;
  for (let i = 0; i < computed.length; i++) {
    diff |= computed.charCodeAt(i) ^ signature.charCodeAt(i);
  }
  return diff === 0;
}

// ── Receipt → transaction UUID conversion ─────────────────────────────────────

export function receiptToTransactionId(
  receipt: string | null | undefined,
): string | null {
  if (!receipt) return null;
  const lower = receipt.toLowerCase();
  if (lower.length !== 32 || !/^[0-9a-f]{32}$/.test(lower)) return null;
  return `${lower.slice(0, 8)}-${lower.slice(8, 12)}-${lower.slice(12, 16)}-${lower.slice(16, 20)}-${lower.slice(20)}`;
}

// ── Subscription duration helper (mirrors verify-subscription-payment) ────────

async function resolveSubscriptionDurationDays(
  supabase: SupabaseClient,
  subscription: SubscriptionRow,
): Promise<number | null> {
  if (subscription.plan_duration_days && subscription.plan_duration_days > 0) {
    return subscription.plan_duration_days;
  }

  if (subscription.plan_id) {
    const { data: plan } = await supabase
      .from("subscription_plans")
      .select("duration_days")
      .eq("id", subscription.plan_id)
      .maybeSingle<{ duration_days: number }>();
    if (plan?.duration_days) return plan.duration_days;
  }

  if (subscription.catalog_node_id) {
    const { data: nodeConfig } = await supabase
      .from("catalog_node_configs")
      .select("config")
      .eq("node_id", subscription.catalog_node_id)
      .eq("module", "vendor_subscription")
      .maybeSingle<{ config: Record<string, unknown> }>();
    const days = (nodeConfig?.config as Record<string, unknown>)?.duration_days;
    if (typeof days === "number" && days > 0) return days;
  }

  return null;
}

// ── Refund event handler ──────────────────────────────────────────────────────

async function handleRefundEvent(
  event: "refund.processed" | "refund.failed",
  refundEntity: RazorpayRefundEntity,
  supabase: SupabaseClient,
): Promise<Response> {
  const gatewayRefundId = refundEntity.id;
  const transactionIdFromNotes = refundEntity.notes?.dodo_transaction_id ?? null;

  let transactionId: string | null = transactionIdFromNotes;

  if (!transactionId) {
    const { data: existing } = await supabase
      .from("refund_transactions")
      .select("id, status, gateway_refund_id")
      .eq("gateway_refund_id", gatewayRefundId)
      .maybeSingle();

    if (existing) {
      if (existing.status === "completed" && event === "refund.processed") {
        return Response.json({ received: true, idempotent: true });
      }
      if (existing.status === "failed" && event === "refund.failed") {
        return Response.json({ received: true, idempotent: true });
      }
      transactionId = existing.id as string;
    }

    if (!transactionId) {
      const receiptTxnId = receiptToTransactionId(refundEntity.receipt);
      if (receiptTxnId) {
        const { data: byReceipt } = await supabase
          .from("refund_transactions")
          .select("id, status, gateway_refund_id")
          .eq("id", receiptTxnId)
          .maybeSingle();

        if (byReceipt) {
          if (byReceipt.status === "completed" && event === "refund.processed") {
            return Response.json({ received: true, idempotent: true });
          }
          if (byReceipt.status === "failed" && event === "refund.failed") {
            return Response.json({ received: true, idempotent: true });
          }
          transactionId = byReceipt.id as string;
        }
      }
    }

    if (!transactionId) {
      return Response.json(
        { received: true, handled: false, reason: "unknown_refund" },
      );
    }
  }

  const { data: txn } = await supabase
    .from("refund_transactions")
    .select("id, status, gateway_refund_id")
    .eq("id", transactionId)
    .maybeSingle();

  if (txn) {
    if (
      event === "refund.processed" &&
      txn.status === "completed" &&
      txn.gateway_refund_id === gatewayRefundId
    ) {
      return Response.json({ received: true, idempotent: true });
    }
    if (event === "refund.failed" && txn.status === "failed") {
      return Response.json({ received: true, idempotent: true });
    }
    if (event === "refund.failed" && txn.status === "completed") {
      console.warn(
        `[razorpay-webhook] refund.failed event for already-completed ` +
          `transaction ${transactionId} (${gatewayRefundId}). ` +
          `Ignoring — a confirmed success is immutable.`,
      );
      return Response.json(
        { received: true, handled: false, reason: "already_complete" },
      );
    }
  }

  if (event === "refund.processed") {
    const { data: result, error } = await supabase.rpc(
      "webhook_complete_refund_transaction",
      {
        p_transaction_id:    transactionId,
        p_gateway_refund_id: gatewayRefundId,
        p_gateway_response:  refundEntity as unknown as Record<string, unknown>,
      },
    );

    if (error) {
      if (error.code === "P0002") {
        return Response.json(
          { received: true, handled: false, reason: "transaction_not_found" },
        );
      }
      console.error(
        `[razorpay-webhook] webhook_complete_refund_transaction failed ` +
          `for transaction ${transactionId}: ${error.message}`,
      );
      return Response.json(
        { error: "Failed to update refund record." },
        { status: 500 },
      );
    }

    return Response.json({
      received: true,
      success: result === "completed",
      idempotent: result !== "completed",
      result,
      gateway_refund_id: gatewayRefundId,
    });
  }

  const failureReason =
    String((refundEntity as Record<string, unknown>)["description"] ?? "") ||
    String((refundEntity as Record<string, unknown>)["error_code"] ?? "") ||
    "Refund failed (refund.failed webhook)";

  const { data: result, error } = await supabase.rpc(
    "webhook_fail_refund_transaction",
    {
      p_transaction_id:    transactionId,
      p_gateway_refund_id: gatewayRefundId,
      p_failure_reason:    failureReason,
      p_gateway_response:  refundEntity as unknown as Record<string, unknown>,
    },
  );

  if (error) {
    if (error.code === "P0002") {
      return Response.json(
        { received: true, handled: false, reason: "transaction_not_found" },
      );
    }
    console.error(
      `[razorpay-webhook] webhook_fail_refund_transaction failed ` +
        `for transaction ${transactionId}: ${error.message}`,
    );
    return Response.json(
      { error: "Failed to update refund record." },
      { status: 500 },
    );
  }

  return Response.json({
    received: true,
    failed: result === "failed",
    idempotent: result !== "failed",
    result,
  });
}

// ── Handler ───────────────────────────────────────────────────────────────────

export default {
  fetch: async (req: Request): Promise<Response> => {
    if (req.method !== "POST") {
      return new Response(null, { status: 405 });
    }

    let rawBody: ArrayBuffer;
    try {
      rawBody = await req.arrayBuffer();
    } catch {
      return Response.json({ error: "Failed to read request body." }, { status: 400 });
    }

    const signature = req.headers.get("X-Razorpay-Signature");

    // Razorpay sends a test POST with no signature when validating a new webhook
    // URL. Return 200 so the URL passes their reachability check.
    if (!signature) {
      return Response.json({ received: true, validation: true });
    }

    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!supabaseUrl || !serviceRoleKey) {
      return Response.json({ error: "Supabase not configured." }, { status: 503 });
    }

    const supabase = createClient(supabaseUrl, serviceRoleKey, {
      auth: { persistSession: false },
    });

    // ── Load webhook secrets (Live + Test + legacy + env var) ───────────────
    const webhookSecrets = await loadCandidateWebhookSecrets(supabase);
    if (webhookSecrets.length === 0) {
      // No secret configured yet — acknowledge without processing.
      // Real payment events will be handled once the secret is set up.
      return Response.json({ received: true, pending_config: true });
    }

    // ── Verify HMAC against configured secrets ──────────────────────────────
    let signatureValid = false;
    for (const secret of webhookSecrets) {
      if (await verifyWebhookSignature(rawBody, signature, secret)) {
        signatureValid = true;
        break;
      }
    }
    if (!signatureValid) {
      return Response.json({ error: "Invalid webhook signature." }, { status: 400 });
    }

    // ── Parse JSON from the already-held raw body ───────────────────────────
    let payload: RazorpayWebhookPayload;
    try {
      payload = JSON.parse(
        new TextDecoder().decode(rawBody),
      ) as RazorpayWebhookPayload;
    } catch {
      return Response.json({ error: "Invalid JSON body." }, { status: 400 });
    }

    const { event } = payload;

    // ── Refund events ─────────────────────────────────────────────────────────
    if (event === "refund.processed" || event === "refund.failed") {
      const refundEntity = payload.payload?.refund?.entity;
      if (!refundEntity?.id) {
        return Response.json({ received: true, handled: false });
      }
      return handleRefundEvent(event, refundEntity, supabase);
    }

    // ── Payment events ────────────────────────────────────────────────────────
    if (event !== "payment.captured" && event !== "payment.failed") {
      return Response.json({ received: true, handled: false });
    }

    const paymentEntity = payload.payload?.payment?.entity;
    if (!paymentEntity?.id || !paymentEntity?.order_id) {
      return Response.json({ received: true, handled: false });
    }

    const razorpayOrderId = paymentEntity.order_id;
    const razorpayPaymentId = paymentEntity.id;

    // ── 1. Look up booking_payments row by gateway_order_id ─────────────────
    const { data: paymentRow, error: lookupError } = await supabase
      .from("booking_payments")
      .select("id, booking_id, gateway, status")
      .eq("gateway_order_id", razorpayOrderId)
      .maybeSingle();

    if (!lookupError && paymentRow) {
      if (paymentRow.gateway !== "razorpay") {
        return Response.json({ received: true, handled: false });
      }

      if (paymentRow.status === "success") {
        return Response.json({ received: true, idempotent: true });
      }
      if (event === "payment.failed" && paymentRow.status === "failed") {
        return Response.json({ received: true, idempotent: true });
      }

      if (event === "payment.captured") {
        const { error: paymentUpdateError } = await supabase
          .from("booking_payments")
          .update({
            status: "success",
            gateway_payment_id: razorpayPaymentId,
            verified_at: new Date().toISOString(),
            gateway_response: paymentEntity as unknown as Record<string, unknown>,
          })
          .eq("id", paymentRow.id);

        if (paymentUpdateError) {
          return Response.json(
            { error: "Failed to update payment record." },
            { status: 500 },
          );
        }

        const { error: bookingUpdateError } = await supabase
          .from("bookings")
          .update({ payment_status: "success" })
          .eq("id", paymentRow.booking_id);

        if (bookingUpdateError) {
          return Response.json(
            { error: "Payment recorded but failed to update booking status." },
            { status: 500 },
          );
        }

        return Response.json({ received: true, success: true });
      }

      const bookingFailureReason =
        paymentEntity.error_description ??
        paymentEntity.error_code ??
        "Payment failed";

      const { error: failedUpdateError } = await supabase
        .from("booking_payments")
        .update({
          status: "failed",
          failure_reason: bookingFailureReason,
          gateway_payment_id: razorpayPaymentId,
          gateway_response: paymentEntity as unknown as Record<string, unknown>,
        })
        .eq("id", paymentRow.id);

      if (failedUpdateError) {
        return Response.json(
          { error: "Failed to update payment record." },
          { status: 500 },
        );
      }

      return Response.json({ received: true, failed: true });
    }

    // ── 2. Try vendor_wallet_topup_attempts ─────────────────────────────────
    const { data: topupAttempt, error: topupLookupError } = await supabase
      .from("vendor_wallet_topup_attempts")
      .select("id, vendor_id, gateway, status")
      .eq("gateway_order_id", razorpayOrderId)
      .maybeSingle<{ id: string; vendor_id: string; gateway: string; status: string }>();

    if (!topupLookupError && topupAttempt) {
      if (topupAttempt.gateway !== "razorpay") {
        return Response.json({ received: true, handled: false });
      }

      if (topupAttempt.status === "success") {
        return Response.json({ received: true, idempotent: true });
      }
      if (event === "payment.failed" && topupAttempt.status === "failed") {
        return Response.json({ received: true, idempotent: true });
      }
      if (event === "payment.failed" && topupAttempt.status === "success") {
        return Response.json(
          { received: true, handled: false, reason: "already_complete" },
        );
      }

      if (event === "payment.captured") {
        const { data: rpcResult, error: rpcError } = await supabase.rpc(
          "complete_vendor_wallet_topup",
          {
            p_topup_attempt_id:   topupAttempt.id,
            p_vendor_id:          topupAttempt.vendor_id,
            p_gateway_payment_id: razorpayPaymentId,
            p_gateway_signature:  "",
            p_gateway_response:   paymentEntity as unknown as Record<string, unknown>,
          },
        );

        if (rpcError) {
          console.error(
            `[razorpay-webhook] complete_vendor_wallet_topup failed for ` +
              `attempt ${topupAttempt.id}: ${rpcError.message}`,
          );
          return Response.json(
            { error: "Failed to credit vendor wallet." },
            { status: 500 },
          );
        }

        const idempotent = rpcResult === "already_complete";
        return Response.json({ received: true, success: true, idempotent });
      }

      const walletFailureReason =
        paymentEntity.error_description ??
        paymentEntity.error_code ??
        "Payment failed";

      const { error: failRpcError } = await supabase.rpc(
        "fail_vendor_wallet_topup",
        {
          p_topup_attempt_id: topupAttempt.id,
          p_failure_reason:   walletFailureReason,
          p_gateway_response: paymentEntity as unknown as Record<string, unknown>,
        },
      );

      if (failRpcError) {
        console.error(
          `[razorpay-webhook] fail_vendor_wallet_topup failed for ` +
            `attempt ${topupAttempt.id}: ${failRpcError.message}`,
        );
        return Response.json(
          { error: "Failed to update top-up record." },
          { status: 500 },
        );
      }

      return Response.json({ received: true, failed: true });
    }

    // ── 3. Try vendor_subscription_payments ─────────────────────────────────
    const { data: subPayment, error: subLookupError } = await supabase
      .from("vendor_subscription_payments")
      .select("id, subscription_id, vendor_id, gateway, status")
      .eq("gateway_order_id", razorpayOrderId)
      .maybeSingle<{
        id: string;
        subscription_id: string;
        vendor_id: string;
        gateway: string | null;
        status: string;
      }>();

    if (subLookupError || !subPayment) {
      return Response.json({ received: true, handled: false });
    }

    if (subPayment.gateway !== "razorpay") {
      return Response.json({ received: true, handled: false });
    }

    if (subPayment.status === "paid") {
      return Response.json({ received: true, idempotent: true });
    }
    if (event === "payment.failed" && subPayment.status === "failed") {
      return Response.json({ received: true, idempotent: true });
    }

    if (event === "payment.captured") {
      const { data: subscription } = await supabase
        .from("vendor_subscriptions")
        .select("id, vendor_id, plan_id, catalog_node_id, status, plan_duration_days")
        .eq("id", subPayment.subscription_id)
        .maybeSingle<SubscriptionRow>();

      const durationDays = subscription
        ? (await resolveSubscriptionDurationDays(supabase, subscription)) ?? 30
        : 30;
      const now = new Date();
      const expiryDate = new Date(now.getTime() + durationDays * 24 * 60 * 60 * 1000);

      const { error: subPayUpdateErr } = await supabase
        .from("vendor_subscription_payments")
        .update({
          status: "paid",
          paid_at: now.toISOString(),
          payment_reference: razorpayPaymentId,
          gateway_payment_id: razorpayPaymentId,
          gateway_response: paymentEntity as unknown as Record<string, unknown>,
        })
        .eq("id", subPayment.id);

      if (subPayUpdateErr) {
        return Response.json(
          { error: "Failed to update subscription payment record." },
          { status: 500 },
        );
      }

      if (subscription) {
        await supabase
          .from("vendor_subscriptions")
          .update({
            status: "active",
            start_date: now.toISOString(),
            expiry_date: expiryDate.toISOString(),
          })
          .eq("id", subscription.id);
      }

      return Response.json({ received: true, success: true });
    }

    // payment.failed for vendor_subscription_payments
    const subFailureReason =
      paymentEntity.error_description ??
      paymentEntity.error_code ??
      "Payment failed";

    await supabase
      .from("vendor_subscription_payments")
      .update({
        status: "failed",
        failure_reason: subFailureReason,
        gateway_payment_id: razorpayPaymentId,
        gateway_response: paymentEntity as unknown as Record<string, unknown>,
      })
      .eq("id", subPayment.id);

    return Response.json({ received: true, failed: true });
  },
};
