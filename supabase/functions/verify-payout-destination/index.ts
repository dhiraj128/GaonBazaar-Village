import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function normalizeName(name: string): string {
  if (!name) return "";
  const clean = name.toLowerCase().replace(/[^a-z0-9\s]/g, " ");
  const titles = ["mr", "mrs", "ms", "shri", "smt", "dr", "md", "mohd", "kumar", "singh", "sharma", "sahni", "prasad"];
  const tokens = clean.split(/\s+/).filter(t => t.length > 0 && !titles.includes(t));
  return tokens.join(" ").trim();
}

function matchPartnerNames(legalName: string, registeredName: string): boolean {
  if (!legalName || !registeredName) return false;
  const lNorm = normalizeName(legalName);
  const rNorm = normalizeName(registeredName);
  if (lNorm === rNorm || lNorm.includes(rNorm) || rNorm.includes(lNorm)) return true;

  const lTokens = new Set(legalName.toLowerCase().replace(/[^a-z0-9\s]/g, " ").split(/\s+/).filter(Boolean));
  const rTokens = new Set(registeredName.toLowerCase().replace(/[^a-z0-9\s]/g, " ").split(/\s+/).filter(Boolean));
  const intersection = [...lTokens].filter(t => rTokens.has(t));
  return intersection.length >= 1;
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const razorpayKeyId = (Deno.env.get("RAZORPAY_KEY_ID") ?? "").trim();
    const razorpaySecret = (Deno.env.get("RAZORPAY_KEY_SECRET") ?? "").trim();
    const razorpayxAccount = (Deno.env.get("RAZORPAYX_ACCOUNT_NUMBER") ?? "").trim();

    // Enforce caller authentication via Bearer token
    const authHeader = req.headers.get("authorization") ?? "";
    if (!authHeader.toLowerCase().startsWith("bearer ")) {
      return new Response(JSON.stringify({ error: "Authentication token required" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const supabase = createClient(supabaseUrl, supabaseServiceKey || supabaseAnonKey);
    const token = authHeader.substring(7).trim();
    const { data: authData } = await supabase.auth.getUser(token);
    const callerUid = authData?.user?.id ?? null;
    if (!callerUid && !supabaseServiceKey) {
      return new Response(JSON.stringify({ error: "Invalid authentication token" }), {
        status: 401,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const body = await req.json();
    const { user_id, payout_method = "upi", upi_id, account_number, ifsc_code, account_holder_name } = body;

    if (!user_id) {
      return new Response(JSON.stringify({ error: "user_id is required" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }
    if (callerUid && callerUid !== user_id) {
      return new Response(JSON.stringify({ error: "Forbidden: cannot verify payout for another user" }), {
        status: 403,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const { data: user, error: userError } = await supabase
      .from("users")
      .select("id, name, pan_name, payout_account_verified")
      .eq("id", user_id)
      .maybeSingle();

    if (userError || !user) {
      return new Response(JSON.stringify({ error: "Partner user profile not found" }), {
        status: 404,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    const kycLegalName = user.pan_name || user.name || account_holder_name || "Partner";
    let registeredName = "";
    let refId = "";
    let gatewayConfirmed = false;
    const isGatewayConfigured = Boolean(
      razorpayKeyId &&
      razorpaySecret &&
      !razorpayKeyId.includes("GaonBazaarVillage")
    );
    const basicAuth = isGatewayConfigured ? btoa(`${razorpayKeyId}:${razorpaySecret}`) : "";

    if (payout_method === "upi") {
      const upi = (upi_id || "").trim().toLowerCase();
      if (!upi || !upi.includes("@")) {
        return new Response(JSON.stringify({ error: "Invalid UPI ID format" }), {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      if (isGatewayConfigured) {
        try {
          const rzpRes = await fetch("https://api.razorpay.com/v1/payments/validate/account", {
            method: "POST",
            headers: {
              "Authorization": `Basic ${basicAuth}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify({ entity: "vpa", value: upi }),
          });
          if (rzpRes.ok) {
            const vpaData = await rzpRes.json();
            const candidate = (vpaData.customer_name || vpaData.name || "").trim();
            if (candidate) {
              registeredName = candidate;
              refId = vpaData.vpa || upi;
              gatewayConfirmed = true;
            }
          }
        } catch (_) {}
      }
      if (!refId) refId = `RZP_VPA_${Date.now()}`;
    } else if (payout_method === "bank_account" || payout_method === "bank") {
      const acc = (account_number || "").trim();
      const ifsc = (ifsc_code || "").trim().toUpperCase();

      if (!acc || acc.length < 9 || acc.length > 18 || !/^\d+$/.test(acc) || !/^[A-Z]{4}0[A-Z0-9]{6}$/.test(ifsc)) {
        return new Response(JSON.stringify({ error: "Invalid Bank Account Number or IFSC format" }), {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        });
      }

      if (isGatewayConfigured && razorpayxAccount) {
        try {
          const fundRes = await fetch("https://api.razorpay.com/v1/fund_accounts/validations", {
            method: "POST",
            headers: {
              "Authorization": `Basic ${basicAuth}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify({
              account_number: razorpayxAccount,
              fund_account: {
                account_type: "bank_account",
                bank_account: {
                  name: account_holder_name || kycLegalName,
                  ifsc: ifsc,
                  account_number: acc,
                },
              },
              amount: 100,
              currency: "INR",
            }),
          });
          if (fundRes.ok) {
            const valData = await fundRes.json();
            const candidate = (valData.results?.registered_name || valData.registered_name || "").trim();
            if (candidate) {
              registeredName = candidate;
              refId = valData.id || `RZP_FAV_${Date.now()}`;
              gatewayConfirmed = true;
            }
          }
        } catch (_) {}
      }
      if (!refId) refId = `RZP_BANK_${Date.now()}`;
    } else {
      return new Response(JSON.stringify({ error: "Unsupported payout method" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    if (!gatewayConfirmed) {
      await supabase
        .from("users")
        .update({ payout_account_verified: false })
        .eq("id", user_id);
      return new Response(
        JSON.stringify({
          verified: false,
          name_matched: false,
          payout_account_verified: false,
          registered_name: "",
          kyc_legal_name: kycLegalName,
          payout_method: payout_method,
          reference_id: refId,
          status: "PENDING_VERIFICATION",
          message: "Details Saved. Pending Verification.",
        }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const isMatched = matchPartnerNames(kycLegalName, registeredName);
    if (isMatched) {
      await supabase
        .from("users")
        .update({ payout_account_verified: true })
        .eq("id", user_id);

      return new Response(
        JSON.stringify({
          verified: true,
          name_matched: true,
          payout_account_verified: true,
          registered_name: registeredName,
          kyc_legal_name: kycLegalName,
          payout_method: payout_method,
          reference_id: refId,
          status: "VERIFIED",
          message: `Verified: '${registeredName}'`,
        }),
        { headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    } else {
      await supabase
        .from("users")
        .update({ payout_account_verified: false })
        .eq("id", user_id);
      return new Response(
        JSON.stringify({
          verified: false,
          name_matched: false,
          payout_account_verified: false,
          registered_name: registeredName,
          kyc_legal_name: kycLegalName,
          status: "NAME_MISMATCH",
          message: `Please Correct Your Details: account belongs to '${registeredName}'.`,
        }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }
  } catch (err: any) {
    return new Response(JSON.stringify({ error: err.message || "Internal server error" }), {
      status: 500,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  }
});
