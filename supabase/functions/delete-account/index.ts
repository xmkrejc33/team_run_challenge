// Deletes the signed-in user's account and data (App Store guideline 5.1.1(v)).
// Activities are deleted explicitly; the profile goes with the auth user
// (on delete cascade); teams and challenges keep existing with originator_id
// set to null.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
  'Access-Control-Allow-Origin': '*',
  'Content-Type': 'application/json',
};

function reply(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: corsHeaders });
}

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (request.method !== 'POST') return reply(405, { ok: false, error: 'Použijte metodu POST.' });

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const authorization = request.headers.get('Authorization');
  if (!supabaseUrl || !anonKey || !serviceRoleKey || !authorization) {
    return reply(401, { ok: false, error: 'Chybí přihlášení.' });
  }

  const client = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data: userData, error: userError } = await client.auth.getUser();
  if (userError || userData.user == null) {
    return reply(401, { ok: false, error: 'Přihlášení není platné.' });
  }
  const userId = userData.user.id;

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const { error: activitiesError } = await adminClient
    .from('activities')
    .delete()
    .eq('user_id', userId);
  if (activitiesError) {
    console.error('Deleting activities failed:', activitiesError);
    return reply(500, { ok: false, error: 'Aktivity se nepodařilo smazat.' });
  }

  const { error: profileError } = await adminClient
    .from('profiles')
    .delete()
    .eq('user_id', userId);
  if (profileError) {
    console.error('Deleting profile failed:', profileError);
    return reply(500, { ok: false, error: 'Profil se nepodařilo smazat.' });
  }

  const { error: deleteUserError } = await adminClient.auth.admin.deleteUser(userId);
  if (deleteUserError) {
    console.error('Deleting auth user failed:', deleteUserError);
    return reply(500, { ok: false, error: 'Účet se nepodařilo smazat.' });
  }

  return reply(200, { ok: true });
});
