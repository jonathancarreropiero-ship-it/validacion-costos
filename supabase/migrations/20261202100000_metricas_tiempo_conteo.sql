CREATE TABLE IF NOT EXISTS public.metricas_tiempo_conteo (
  costo_id bigint NOT NULL REFERENCES public.costos(id) ON DELETE CASCADE,
  numero_conteo integer NOT NULL CHECK (numero_conteo BETWEEN 1 AND 3),
  usuario_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  iniciado_en timestamptz NOT NULL,
  finalizado_en timestamptz NOT NULL,
  duracion_ms bigint NOT NULL CHECK (duracion_ms >= 0),
  lineas_medidas integer NOT NULL DEFAULT 0 CHECK (lineas_medidas >= 0),
  items jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(items) = 'array'),
  actualizado_en timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (costo_id, numero_conteo, usuario_id),
  CHECK (finalizado_en >= iniciado_en)
);

ALTER TABLE public.metricas_tiempo_conteo ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.metricas_tiempo_conteo FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.registrar_metricas_tiempo_conteo(
  p_costo_id bigint,
  p_numero_conteo integer,
  p_iniciado_en timestamptz,
  p_finalizado_en timestamptz,
  p_duracion_ms bigint,
  p_lineas_medidas integer,
  p_items jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_rol text;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'Usuario no autenticado.'; END IF;
  SELECT role INTO v_rol
  FROM public.user_roles
  WHERE user_id = v_uid AND role IN ('admin', 'auditor')
  LIMIT 1;
  IF v_rol IS NULL THEN RAISE EXCEPTION 'No autorizado.'; END IF;

  IF p_numero_conteo NOT BETWEEN 1 AND 3
     OR p_duracion_ms < 0
     OR p_lineas_medidas < 0
     OR p_items IS NULL
     OR jsonb_typeof(p_items) <> 'array'
     OR p_iniciado_en IS NULL
     OR p_finalizado_en IS NULL
     OR p_finalizado_en < p_iniciado_en THEN
    RAISE EXCEPTION 'Metricas de conteo invalidas.';
  END IF;

  IF NOT EXISTS (
    SELECT 1
    FROM public.conteos co
    JOIN public.detalle_costos dc ON dc.id = co.detalle_costo_id
    WHERE dc.costo_id = p_costo_id
      AND co.numero_conteo = p_numero_conteo
      AND co.auditor_id = v_uid
  ) AND NOT EXISTS (
    SELECT 1
    FROM public.costo_apoyo_sesiones s
    WHERE s.costo_id = p_costo_id
      AND s.numero_conteo = p_numero_conteo
      AND (
        (s.usuario_1 = v_uid AND s.envio_1 IS NOT NULL)
        OR (s.usuario_2 = v_uid AND s.envio_2 IS NOT NULL)
      )
  ) THEN
    RAISE EXCEPTION 'No existe un conteo guardado por este usuario.';
  END IF;

  INSERT INTO public.metricas_tiempo_conteo (
    costo_id, numero_conteo, usuario_id, iniciado_en, finalizado_en,
    duracion_ms, lineas_medidas, items, actualizado_en
  ) VALUES (
    p_costo_id, p_numero_conteo, v_uid, p_iniciado_en, p_finalizado_en,
    p_duracion_ms, p_lineas_medidas, p_items, now()
  )
  ON CONFLICT (costo_id, numero_conteo, usuario_id) DO UPDATE SET
    iniciado_en = EXCLUDED.iniciado_en,
    finalizado_en = EXCLUDED.finalizado_en,
    duracion_ms = EXCLUDED.duracion_ms,
    lineas_medidas = EXCLUDED.lineas_medidas,
    items = EXCLUDED.items,
    actualizado_en = now();

  RETURN jsonb_build_object('success', true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.obtener_metricas_tiempo_conteo_admin(p_costo_id bigint)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_rol text;
  v_estado text;
  v_resultado jsonb;
BEGIN
  SELECT role INTO v_rol
  FROM public.user_roles
  WHERE user_id = auth.uid() AND role = 'admin'
  LIMIT 1;
  IF v_rol IS NULL THEN RAISE EXCEPTION 'Solo un administrador puede consultar estas metricas.'; END IF;

  SELECT estado INTO v_estado FROM public.costos WHERE id = p_costo_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'El costo no existe.'; END IF;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'numero_conteo', m.numero_conteo,
        'usuario_id', m.usuario_id,
        'iniciado_en', m.iniciado_en,
        'finalizado_en', m.finalizado_en,
        'duracion_ms', m.duracion_ms,
        'lineas_medidas', m.lineas_medidas,
        'items', m.items,
        'actualizado_en', m.actualizado_en
      ) ORDER BY m.numero_conteo, m.iniciado_en
    ),
    '[]'::jsonb
  )
  INTO v_resultado
  FROM public.metricas_tiempo_conteo m
  WHERE m.costo_id = p_costo_id
    AND (
      EXISTS (
        SELECT 1
        FROM public.conteos co
        JOIN public.detalle_costos dc ON dc.id = co.detalle_costo_id
        WHERE dc.costo_id = m.costo_id
          AND co.numero_conteo = m.numero_conteo
          AND co.auditor_id = m.usuario_id
      )
      OR EXISTS (
        SELECT 1
        FROM public.costo_apoyo_sesiones s
        WHERE s.costo_id = m.costo_id
          AND s.numero_conteo = m.numero_conteo
          AND (
            (s.usuario_1 = m.usuario_id AND s.envio_1 IS NOT NULL)
            OR (s.usuario_2 = m.usuario_id AND s.envio_2 IS NOT NULL)
          )
      )
    );

  RETURN jsonb_build_object('completado', v_estado = 'terminado', 'estado', v_estado, 'sesiones', v_resultado);
END;
$function$;

REVOKE ALL ON FUNCTION public.registrar_metricas_tiempo_conteo(bigint, integer, timestamptz, timestamptz, bigint, integer, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_metricas_tiempo_conteo(bigint, integer, timestamptz, timestamptz, bigint, integer, jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.obtener_metricas_tiempo_conteo_admin(bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.obtener_metricas_tiempo_conteo_admin(bigint) TO authenticated;

CREATE INDEX IF NOT EXISTS metricas_tiempo_conteo_costo_numero_idx
  ON public.metricas_tiempo_conteo(costo_id, numero_conteo);

-- Borra mediciones del conteo actual cuando se eliminan sus resultados
-- (por ejemplo, al reiniciar el costo), para no mezclar intentos distintos.
CREATE OR REPLACE FUNCTION public.limpiar_metricas_tiempo_conteo_al_borrar()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
  v_costo_id bigint;
BEGIN
  SELECT costo_id INTO v_costo_id
  FROM public.detalle_costos
  WHERE id = OLD.detalle_costo_id;

  IF v_costo_id IS NOT NULL THEN
    DELETE FROM public.metricas_tiempo_conteo
    WHERE costo_id = v_costo_id
      AND numero_conteo = OLD.numero_conteo;
  END IF;

  RETURN OLD;
END;
$function$;

REVOKE ALL ON FUNCTION public.limpiar_metricas_tiempo_conteo_al_borrar() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS limpiar_metricas_tiempo_conteo_al_borrar ON public.conteos;
CREATE TRIGGER limpiar_metricas_tiempo_conteo_al_borrar
AFTER DELETE ON public.conteos
FOR EACH ROW
EXECUTE FUNCTION public.limpiar_metricas_tiempo_conteo_al_borrar();