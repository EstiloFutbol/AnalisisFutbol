-- Test manual (SQL Editor, tras aplicar la migración 20261230). No deja datos: ROLLBACK.
BEGIN;

-- 1) Permisos y search_path
DO $$
BEGIN
  ASSERT NOT has_function_privilege('anon', 'public.get_leaderboard()', 'EXECUTE'), 'anon ejecuta get_leaderboard';
  ASSERT NOT has_function_privilege('anon', 'public.place_bet(integer,text,numeric)', 'EXECUTE'), 'anon ejecuta place_bet';
  ASSERT has_function_privilege('authenticated', 'public.place_bet(integer,text,numeric)', 'EXECUTE');
  ASSERT (SELECT bool_and(proconfig::text LIKE '%search_path%') FROM pg_proc
          WHERE proname IN ('get_leaderboard','place_bet') AND pronamespace = 'public'::regnamespace),
         'falta search_path';
END $$;

-- 2) get_leaderboard no filtra correos ni UUID de usuarios
DO $$
BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM public.get_leaderboard() l
                     JOIN auth.users u ON split_part(u.email,'@',1) = l.display_name
                     WHERE l.user_id IS NULL AND l.bettor_profile_id IS NULL
                       AND NOT EXISTS (SELECT 1 FROM public.user_profiles p WHERE p.id=u.id AND p.display_name=l.display_name)),
         'display_name derivado del email';
  ASSERT NOT EXISTS (SELECT 1 FROM public.get_leaderboard() WHERE user_id IS NOT NULL), 'user_id expuesto';
END $$;

-- 3) place_bet sin sesión (auth.uid() NULL) devuelve error y no apuesta
DO $$
DECLARE r json;
BEGIN
  PERFORM set_config('request.jwt.claims', '', true);
  r := public.place_bet(-1, 'home', 10);
  ASSERT r->>'error' IS NOT NULL, 'place_bet sin sesión debería fallar';
  r := public.place_bet(-1, 'xx', 10);
  ASSERT r->>'error' IS NOT NULL;
END $$;

ROLLBACK;
