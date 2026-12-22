import { createClient } from "npm:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://santinoriboldi07-tech.github.io",
  "http://localhost:5500",
  "http://127.0.0.1:5500",
]);

const corsHeaders = {
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};

function json(data: unknown, status: number, origin: string | null) {
  const headers = new Headers({
    "Content-Type": "application/json",
    ...corsHeaders,
  });
  if (origin && allowedOrigins.has(origin)) {
    headers.set("Access-Control-Allow-Origin", origin);
  }
  return new Response(JSON.stringify(data), { status, headers });
}

function cleanText(value: unknown, max: number): string {
  return typeof value === "string" ? value.trim().slice(0, max) : "";
}

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin");
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      headers: {
        ...corsHeaders,
        ...(origin && allowedOrigins.has(origin)
          ? { "Access-Control-Allow-Origin": origin }
          : {}),
      },
    });
  }

  if (req.method !== "POST") return json({ error: "Método no permitido." }, 405, origin);
  if (!origin || !allowedOrigins.has(origin)) return json({ error: "Origen no permitido." }, 403, origin);

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const secretKeysRaw = Deno.env.get("SUPABASE_SECRET_KEYS");
    const legacyServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const secretKey = secretKeysRaw
      ? JSON.parse(secretKeysRaw).default
      : legacyServiceKey;

    if (!supabaseUrl || !secretKey) {
      console.error("Faltan secretos de Supabase para create-order.");
      return json({ error: "El servicio de pedidos no está configurado." }, 500, origin);
    }

    // CAPTCHA is mandatory: the public endpoint must not accept anonymous spam.
    const captchaSecret = Deno.env.get("TURNSTILE_SECRET_KEY");
    if (!captchaSecret) {
      return json({ error: "La protección antispam todavía no está configurada." }, 503, origin);
    }

    const body = await req.json();
    const captchaToken = cleanText(body?.captcha_token, 4096);
    if (!captchaToken) return json({ error: "Completá la verificación de seguridad." }, 400, origin);

    const captchaResponse = await fetch("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        secret: captchaSecret,
        response: captchaToken,
        ...(req.headers.get("cf-connecting-ip")
          ? { remoteip: req.headers.get("cf-connecting-ip")! }
          : {}),
      }),
    });
    const captchaResult = await captchaResponse.json();
    if (!captchaResponse.ok || captchaResult.success !== true) {
      return json({ error: "No se pudo validar la verificación antispam. Intentá de nuevo." }, 400, origin);
    }

    const idempotencyKey = cleanText(body?.idempotency_key, 64).toLowerCase();
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(idempotencyKey)) {
      return json({ error: "No se pudo identificar este intento de compra. Actualizá el checkout e intentá nuevamente." }, 400, origin);
    }

    const customerName = cleanText(body?.customer_name, 120);
    const phone = cleanText(body?.phone, 40);
    const delivery = cleanText(body?.delivery_method, 80);
    const address = cleanText(body?.address, 300);
    const notes = cleanText(body?.notes, 1000);
    const payment = cleanText(body?.payment_method, 20).toLowerCase();
    const rawItems = body?.items;

    const allowedDelivery = new Set([
      "Retiro coordinado",
      "Envío local gratis (La Emilia)",
      "Envío nacional (costo a coordinar)",
    ]);

    if (customerName.length < 2 || phone.length < 6 || !allowedDelivery.has(delivery)) {
      return json({ error: "Revisá tu nombre, teléfono y modalidad de entrega." }, 400, origin);
    }
    if (payment !== "efectivo" && payment !== "transferencia") {
      return json({ error: "Medio de pago inválido." }, 400, origin);
    }
    if (delivery !== "Retiro coordinado" && address.length < 5) {
      return json({ error: "Falta la dirección de entrega." }, 400, origin);
    }
    if (!Array.isArray(rawItems) || rawItems.length < 1 || rawItems.length > 20) {
      return json({ error: "El carrito no es válido." }, 400, origin);
    }

    const quantities = new Map<string, number>();
    const colors = new Map<string, string>();
    for (const item of rawItems) {
      const id = cleanText(item?.product_id, 100);
      const quantity = Number(item?.quantity);
      if (!id || !Number.isSafeInteger(quantity) || quantity < 1 || quantity > 20) {
        return json({ error: "Hay un producto o cantidad inválida." }, 400, origin);
      }
      quantities.set(id, (quantities.get(id) ?? 0) + quantity);
      colors.set(id, cleanText(item?.color, 60));
    }
    if ([...quantities.values()].some((quantity) => quantity > 20)) {
      return json({ error: "La cantidad solicitada supera el límite por producto." }, 400, origin);
    }

    const admin = createClient(supabaseUrl, secretKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });

    const normalizedItems = [...quantities.entries()].map(([product_id, quantity]) => ({
      product_id,
      quantity,
      color: colors.get(product_id) ?? "",
    }));

    // The database RPC locks product rows, checks stock, reserves units and
    // inserts the pending order in one transaction.
    const { data: result, error: orderError } = await admin.rpc("create_order_with_stock", {
      p_idempotency_key: idempotencyKey,
      p_customer_name: customerName,
      p_phone: phone,
      p_delivery_method: delivery,
      p_address: address || null,
      p_notes: notes || null,
      p_payment_method: payment,
      p_items: normalizedItems,
    });

    if (orderError || !result?.order_id) {
      console.error("No se pudo reservar stock y crear el pedido:", orderError?.message ?? "respuesta incompleta");
      const message = orderError?.message ?? "";
      if (message.includes("STOCK_INSUFFICIENT")) {
        return json({ error: "No hay stock suficiente de uno de los productos. Actualizá el carrito." }, 409, origin);
      }
      if (message.includes("PRODUCT_UNAVAILABLE") || message.includes("PRODUCT_PRICE_UNAVAILABLE")) {
        return json({ error: "Uno de los productos ya no está disponible." }, 409, origin);
      }
      return json({ error: "No se pudo registrar el pedido. Intentá nuevamente." }, 500, origin);
    }

    return json({
      ok: true,
      replayed: result.replayed === true,
      order_id: result.order_id,
      items: result.items,
      subtotal: result.subtotal,
      discount: result.discount,
      total: result.total,
      payment_method: result.payment_method,
      status: "pending",
      stock_reserved: true,
    }, result.replayed === true ? 200 : 201, origin);
  } catch (error) {
    console.error("Error inesperado en create-order:", error);
    return json({ error: "Ocurrió un error al procesar el pedido." }, 400, origin);
  }
});
