-- =============================================================
-- Seguridad: endurecer get_leaderboard y place_bet (issue #13)
-- NO aplicada automáticamente: revisar y ejecutar a mano en el SQL Editor.
-- Idempotente (CREATE OR REPLACE; misma firma y mismo tipo de retorno).
--
-- get_leaderboard: dejaba de ser privada para cualquier usuario con sesión:
--   * display_name caía a split_part(email,'@',1) (parte local del correo)
--     y se leía auth.users -> se elimina; fallback 'Usuario'.
--   * user_id (UUID) se devolvía y la app no lo usa -> ahora NULL.
-- place_bet: ya usaba auth.uid() y validaba tipo, importe, partido, cierre y
--   cuotas. Se corrige la carrera de saldo (SELECT ... FOR UPDATE y UPDATE con
--   balance >= p_stake) y no se devuelve SQLERRM al cliente.
-- Las dos conservan search_path fijo; se reafirman los permisos.
-- El aviso "Signed-In Users Can Execute" seguirá saliendo: es por diseño.
-- =============================================================

CREATE OR REPLACE FUNCTION public.get_leaderboard()
 RETURNS TABLE(display_name text, bettor_profile_id uuid, user_id uuid, total_bets bigint, won_bets bigint, lost_bets bigint, void_bets bigint, total_stake_eur numeric, profit_eur numeric, roi numeric)
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
    SELECT * FROM (
        SELECT
            bp.display_name,
            bp.id             AS bettor_profile_id,
            NULL::uuid        AS user_id,
            COUNT(*)          AS total_bets,
            COUNT(*) FILTER (WHERE rb.status = 'won')  AS won_bets,
            COUNT(*) FILTER (WHERE rb.status = 'lost') AS lost_bets,
            COUNT(*) FILTER (WHERE rb.status = 'void') AS void_bets,
            COALESCE(SUM(CASE WHEN rb.status IN ('won','lost')
                     THEN CASE WHEN rb.currency = 'USD' THEN rb.stake / 1.09 ELSE rb.stake END
                     ELSE 0 END), 0) AS total_stake_eur,
            COALESCE(SUM(CASE rb.status
                    WHEN 'won'  THEN CASE WHEN rb.currency = 'USD' THEN (rb.potential_payout - rb.stake) / 1.09 ELSE rb.potential_payout - rb.stake END
                    WHEN 'lost' THEN CASE WHEN rb.currency = 'USD' THEN -rb.stake / 1.09 ELSE -rb.stake END
                    ELSE 0 END), 0) AS profit_eur,
            CASE
                WHEN COALESCE(SUM(CASE WHEN rb.status IN ('won','lost') THEN CASE WHEN rb.currency='USD' THEN rb.stake/1.09 ELSE rb.stake END ELSE 0 END), 0) > 0
                THEN ROUND(
                    COALESCE(SUM(CASE rb.status
                        WHEN 'won'  THEN CASE WHEN rb.currency='USD' THEN (rb.potential_payout-rb.stake)/1.09 ELSE rb.potential_payout-rb.stake END
                        WHEN 'lost' THEN CASE WHEN rb.currency='USD' THEN -rb.stake/1.09 ELSE -rb.stake END
                        ELSE 0 END), 0)
                    /
                    COALESCE(SUM(CASE WHEN rb.status IN ('won','lost') THEN CASE WHEN rb.currency='USD' THEN rb.stake/1.09 ELSE rb.stake END ELSE 0 END), 0)
                    * 100, 2)
                ELSE 0
            END AS roi
        FROM bettor_profiles bp
        JOIN real_bets rb ON rb.bettor_profile_id = bp.id
        WHERE bp.is_active = true
        GROUP BY bp.id, bp.display_name
        HAVING COUNT(*) FILTER (WHERE rb.status IN ('won','lost')) > 0

        UNION ALL

        -- Usuarios con sesión: sin email (ni parte local) y sin UUID.
        SELECT
            COALESCE(up.display_name, 'Usuario') AS display_name,
            NULL::uuid        AS bettor_profile_id,
            NULL::uuid        AS user_id,
            COUNT(*)          AS total_bets,
            COUNT(*) FILTER (WHERE rb.status = 'won')  AS won_bets,
            COUNT(*) FILTER (WHERE rb.status = 'lost') AS lost_bets,
            COUNT(*) FILTER (WHERE rb.status = 'void') AS void_bets,
            COALESCE(SUM(CASE WHEN rb.status IN ('won','lost')
                     THEN CASE WHEN rb.currency = 'USD' THEN rb.stake / 1.09 ELSE rb.stake END
                     ELSE 0 END), 0) AS total_stake_eur,
            COALESCE(SUM(CASE rb.status
                    WHEN 'won'  THEN CASE WHEN rb.currency = 'USD' THEN (rb.potential_payout - rb.stake) / 1.09 ELSE rb.potential_payout - rb.stake END
                    WHEN 'lost' THEN CASE WHEN rb.currency = 'USD' THEN -rb.stake / 1.09 ELSE -rb.stake END
                    ELSE 0 END), 0) AS profit_eur,
            CASE
                WHEN COALESCE(SUM(CASE WHEN rb.status IN ('won','lost') THEN CASE WHEN rb.currency='USD' THEN rb.stake/1.09 ELSE rb.stake END ELSE 0 END), 0) > 0
                THEN ROUND(
                    COALESCE(SUM(CASE rb.status
                        WHEN 'won'  THEN CASE WHEN rb.currency='USD' THEN (rb.potential_payout-rb.stake)/1.09 ELSE rb.potential_payout-rb.stake END
                        WHEN 'lost' THEN CASE WHEN rb.currency='USD' THEN -rb.stake/1.09 ELSE -rb.stake END
                        ELSE 0 END), 0)
                    /
                    COALESCE(SUM(CASE WHEN rb.status IN ('won','lost') THEN CASE WHEN rb.currency='USD' THEN rb.stake/1.09 ELSE rb.stake END ELSE 0 END), 0)
                    * 100, 2)
                ELSE 0
            END AS roi
        FROM user_profiles up
        JOIN real_bets rb ON rb.user_id = up.id
        WHERE rb.bettor_profile_id IS NULL
        GROUP BY up.id, up.display_name
        HAVING COUNT(*) FILTER (WHERE rb.status IN ('won','lost')) > 0
    ) AS combined
    ORDER BY combined.roi DESC, combined.profit_eur DESC;
$function$;

CREATE OR REPLACE FUNCTION public.place_bet(p_match_id integer, p_bet_type text, p_stake numeric)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_user_id   UUID := auth.uid();
    v_match     matches%ROWTYPE;
    v_odds      NUMERIC;
    v_payout    NUMERIC;
    v_balance   NUMERIC;
    v_kickoff   TIMESTAMPTZ;
BEGIN
    IF v_user_id IS NULL THEN
        RETURN json_build_object('error', 'Debes iniciar sesión para apostar.');
    END IF;
    IF p_bet_type NOT IN ('home', 'draw', 'away') THEN
        RETURN json_build_object('error', 'Tipo de apuesta inválido.');
    END IF;
    IF p_stake IS NULL OR p_stake <= 0 THEN
        RETURN json_build_object('error', 'La apuesta debe ser mayor que 0.');
    END IF;

    SELECT * INTO v_match FROM matches WHERE id = p_match_id;
    IF NOT FOUND THEN
        RETURN json_build_object('error', 'Partido no encontrado.');
    END IF;
    IF v_match.home_goals IS NOT NULL AND v_match.away_goals IS NOT NULL THEN
        RETURN json_build_object('error', 'Las apuestas para este partido ya están cerradas (resultado registrado).');
    END IF;

    IF v_match.match_date IS NOT NULL THEN
        BEGIN
            IF v_match.kick_off_time IS NOT NULL THEN
                v_kickoff := (v_match.match_date::TEXT || ' ' || v_match.kick_off_time)::TIMESTAMP
                             AT TIME ZONE 'Europe/Madrid';
            ELSE
                v_kickoff := (v_match.match_date::TEXT || ' 00:00:00')::TIMESTAMP
                             AT TIME ZONE 'Europe/Madrid';
            END IF;
            IF NOW() >= v_kickoff THEN
                RETURN json_build_object('error', 'El partido ya ha comenzado. Las apuestas están cerradas.');
            END IF;
        EXCEPTION WHEN OTHERS THEN
            IF v_match.match_date < CURRENT_DATE THEN
                RETURN json_build_object('error', 'Las apuestas para este partido ya están cerradas.');
            END IF;
        END;
    END IF;

    IF v_match.home_odds IS NULL OR v_match.draw_odds IS NULL OR v_match.away_odds IS NULL THEN
        RETURN json_build_object('error', 'Este partido no tiene cuotas disponibles.');
    END IF;

    IF    p_bet_type = 'home' THEN v_odds := v_match.home_odds;
    ELSIF p_bet_type = 'draw' THEN v_odds := v_match.draw_odds;
    ELSE                            v_odds := v_match.away_odds;
    END IF;

    v_payout := ROUND(p_stake * v_odds, 2);

    -- FOR UPDATE: bloquea la fila para que dos apuestas simultáneas no
    -- lean el mismo saldo y lo superen.
    SELECT balance INTO v_balance FROM user_profiles WHERE id = v_user_id FOR UPDATE;
    IF v_balance IS NULL THEN
        RETURN json_build_object('error', 'Perfil de usuario no encontrado.');
    END IF;
    IF v_balance < p_stake THEN
        RETURN json_build_object(
            'error', format('Saldo insuficiente. Tu saldo: %s monedas.', round(v_balance))
        );
    END IF;

    UPDATE user_profiles SET balance = balance - p_stake
    WHERE id = v_user_id AND balance >= p_stake;

    INSERT INTO bets (user_id, match_id, bet_type, odds, stake, potential_payout, status)
    VALUES (v_user_id, p_match_id, p_bet_type, v_odds, p_stake, v_payout, 'pending');

    RETURN json_build_object(
        'success',          true,
        'odds',             v_odds,
        'stake',            p_stake,
        'potential_payout', v_payout
    );

EXCEPTION
    WHEN unique_violation THEN
        RETURN json_build_object('error', 'Ya tienes una apuesta en este partido.');
    WHEN OTHERS THEN
        RETURN json_build_object('error', 'Error al procesar la apuesta.');
END;
$function$;

REVOKE EXECUTE ON FUNCTION public.get_leaderboard() FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.get_leaderboard() TO authenticated;
REVOKE EXECUTE ON FUNCTION public.place_bet(integer, text, numeric) FROM PUBLIC, anon;
GRANT  EXECUTE ON FUNCTION public.place_bet(integer, text, numeric) TO authenticated;
