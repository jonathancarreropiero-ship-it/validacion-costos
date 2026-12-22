CREATE OR REPLACE FUNCTION public.resumen_resultados_costos_auditor()
RETURNS TABLE(
  costo_id bigint,
  numero_conteo integer,
  lineas_evaluadas bigint,
  lineas_con_diferencia bigint,
  lineas_conformes bigint,
  fecha_realizado timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL OR NOT EXISTS (
    SELECT 1
    FROM public.user_roles
    WHERE user_id = v_uid AND role IN ('admin', 'auditor')
  ) THEN
    RAISE EXCEPTION 'No autorizado.';
  END IF;

  RETURN QUERY
  SELECT
    dc.costo_id,
    co.numero_conteo,
    count(*)::bigint AS lineas_evaluadas,
    count(*) FILTER (
      WHERE lower(replace(trim(co.resultado), ' ', '_')) IN ('diferencia', 'no_conforme')
    )::bigint AS lineas_con_diferencia,
    count(*) FILTER (
      WHERE lower(trim(co.resultado)) = 'conforme'
    )::bigint AS lineas_conformes,
    max(co.created_at) AS fecha_realizado
  FROM public.conteos co
  JOIN public.detalle_costos dc ON dc.id = co.detalle_costo_id
  GROUP BY dc.costo_id, co.numero_conteo
  ORDER BY dc.costo_id, co.numero_conteo;
END;
$function$;

REVOKE ALL ON FUNCTION public.resumen_resultados_costos_auditor() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resumen_resultados_costos_auditor() TO authenticated;