// Permanently deletes the signed-in account: stored files first, then the auth user, which
// cascades to every row. This needs the service role, so it cannot run in the app.
import { createClient } from "npm:@supabase/supabase-js@2";
import { deleteAccount } from "./delete.ts";

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const token = req.headers.get("authorization")?.replace(/^Bearer /i, "");
  if (!token) return json({ error: "Sign in first" }, 401);

  const url = Deno.env.get("SUPABASE_URL")!;
  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
  const { data: { user }, error } = await admin.auth.getUser(token);
  if (error || !user?.email) return json({ error: "Sign in first" }, 401);

  // A stolen session alone must not be able to erase an account.
  const { password } = await req.json().catch(() => ({}));
  if (typeof password !== "string" || !password) return json({ error: "Enter your password" }, 400);
  const check = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, { auth: { persistSession: false } });
  const { error: wrong } = await check.auth.signInWithPassword({ email: user.email, password });
  if (wrong) return json({ error: "That password is not correct" }, 403);

  try {
    await deleteAccount(admin, user.id);
    return json({ deleted: true });
  } catch (e) {
    console.error("delete-account failed:", e instanceof Error ? e.message : "unknown error");
    return json({ error: "Your account could not be deleted. Try again." }, 500);
  }
});
