-- =============================================================
-- Seguridad: cerrar funciones SECURITY DEFINER expuestas (issue #8)
-- NO aplicada automáticamente: revisar y ejecutar a mano en el SQL Editor.
-- Idempotente. Revoca EXECUTE a PUBLIC/anon/authenticated y fija search_path.
--
-- Uso desde el navegador (anon key + sesión):
--   place_bet(INTEGER, TEXT, NUMERIC)  -> authenticated (se mantiene)
--   get_leaderboard()                  -> authenticated (se mantiene; la página
--                                         /apuestas exige sesión iniciada)
-- Resto: solo triggers (no necesitan EXECUTE) o service_role (Edge Function).
-- =============================================================

-- Nota: en Postgres, EXECUTE se concede a PUBLIC por defecto; por eso se
-- revoca también de PUBLIC (si no, anon seguiría pudiendo ejecutar).

-- 1) Funciones llamadas por RPC desde la app: solo authenticated.
--    Se localizan por nombre en pg_proc (get_leaderboard no está en el repo,
--    así que no se asume su firma).
DO $$
DECLARE r record;
BEGIN
    FOR r IN
        SELECT p.oid::regprocedure AS sig
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname IN ('place_bet', 'get_leaderboard')
    LOOP
        EXECUTE format('ALTER FUNCTION %s SET search_path = public, pg_temp', r.sig);
        EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon', r.sig);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', r.sig);
    END LOOP;
END $$;

-- 2) Funciones de trigger: las ejecuta el trigger, nadie debe llamarlas por RPC.
DO $$
DECLARE r record;
BEGIN
    FOR r IN
        SELECT p.oid::regprocedure AS sig
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public'
          AND p.proname IN ('create_user_profile', 'settle_match_bets', 'settle_ai_bets')
    LOOP
        EXECUTE format('ALTER FUNCTION %s SET search_path = public, pg_temp', r.sig);
        EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.sig);
    END LOOP;
END $$;

-- 3) Solo service_role (Edge Function de la IA).
DO $$
DECLARE r record;
BEGIN
    FOR r IN
        SELECT p.oid::regprocedure AS sig
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
        WHERE n.nspname = 'public' AND p.proname = 'increment_chat_usage'
    LOOP
        EXECUTE format('ALTER FUNCTION %s SET search_path = public, pg_temp', r.sig);
        EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', r.sig);
        EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', r.sig);
    END LOOP;
END $$;

-- 4) Comprobación (ejecutar tras aplicar): no debe quedar ninguna fila
--    SECURITY DEFINER ejecutable por anon salvo lo esperado.
-- SELECT p.oid::regprocedure, has_function_privilege('anon', p.oid, 'EXECUTE') AS anon,
--        has_function_privilege('authenticated', p.oid, 'EXECUTE') AS auth, p.proconfig
-- FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
-- WHERE n.nspname = 'public' AND p.prosecdef;
