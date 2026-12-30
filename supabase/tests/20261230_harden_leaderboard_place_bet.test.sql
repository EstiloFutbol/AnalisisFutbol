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

-- 4) Saldo insuficiente: devuelve el mensaje exacto (no «Error al procesar la apuesta»)
-- Usa un usuario y un partido abiertos ya existentes; si no hay, avisa y no falla.
DO $$
DECLARE r json; v_uid uuid; v_bal numeric; v_match int;
BEGIN
  SELECT id, balance INTO v_uid, v_bal FROM public.user_profiles WHERE balance IS NOT NULL LIMIT 1;
  SELECT id INTO v_match FROM public.matches
   WHERE home_goals IS NULL AND away_goals IS NULL AND match_date > CURRENT_DATE + 1
     AND home_odds IS NOT NULL AND draw_odds IS NOT NULL AND away_odds IS NOT NULL
   LIMIT 1;
  IF v_uid IS NULL OR v_match IS NULL THEN
    RAISE NOTICE 'Prueba 4 omitida: no hay usuario o partido abierto con cuotas';
    RETURN;
  END IF;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_uid, 'role', 'authenticated')::text, true);
  r := public.place_bet(v_match, 'home', v_bal + 1000);
  ASSERT r->>'error' = format('Saldo insuficiente. Tu saldo: %s monedas.', round(v_bal)),
         'mensaje de saldo insuficiente incorrecto: ' || coalesce(r->>'error', 'NULL');
END $$;

ROLLBACK;
