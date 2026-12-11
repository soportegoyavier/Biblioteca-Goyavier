-- 043 (2026-12-11): pausa de los recordatorios automáticos (fin del año escolar).
-- Aplicada en producción con apply_migration «pausa_recordatorios».
--
-- Mientras bib_recordatorios_pausa.pausado = true (y hoy <= hasta, si se puso fecha), las tres
-- vistas de recordatorios devuelven vacío y el script de Google (verificarFechasMes, 7 a. m.)
-- no manda «Tienes entregas pendientes de confirmar» ni los de materiales/libros vencidos.
-- El resto de correos (entregas en vivo, alertas internas, reporte mensual) sigue igual.
--
-- REACTIVAR al volver a clases:
--   UPDATE bib_recordatorios_pausa SET pausado = false, actualizado_en = now();
-- (o poner fecha de regreso: UPDATE bib_recordatorios_pausa SET hasta = '2027-01-25';)

CREATE TABLE IF NOT EXISTS public.bib_recordatorios_pausa (
  id int PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  pausado boolean NOT NULL DEFAULT false,
  hasta date,
  motivo text,
  actualizado_en timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.bib_recordatorios_pausa ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS bib_recordatorios_pausa_select ON public.bib_recordatorios_pausa;
CREATE POLICY bib_recordatorios_pausa_select ON public.bib_recordatorios_pausa FOR SELECT TO authenticated, anon USING (true);
INSERT INTO public.bib_recordatorios_pausa (id, pausado, motivo)
VALUES (1, true, 'Fin del año escolar 2026 (pedido del usuario 2026-12-11)')
ON CONFLICT (id) DO UPDATE SET pausado = true, motivo = EXCLUDED.motivo, actualizado_en = now();

CREATE OR REPLACE FUNCTION public.bib_recordatorios_activos()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT NOT EXISTS (SELECT 1 FROM bib_recordatorios_pausa p
                      WHERE p.pausado AND (p.hasta IS NULL OR current_date <= p.hasta))
$$;

CREATE OR REPLACE VIEW public.bib_vista_recordatorios_pendientes AS
 SELECT t.id AS trabajo_id, t.destinatario_email, t.profesor, t.fecha_entrega, t.archivos, t.total_hojas, s.id_solicitud, s.asunto
   FROM bib_trabajos_impresion t JOIN bib_solicitudes s ON s.id = t.solicitud_id
  WHERE t.estado = 'entregado' AND t.recepcion_confirmada = false AND t.destinatario_email IS NOT NULL
    AND t.fecha_entrega <= now() - interval '7 days'
    AND (t.recordatorio_enviado_en IS NULL OR t.recordatorio_enviado_en < now() - interval '3 days')
    AND bib_recordatorios_activos();

CREATE OR REPLACE VIEW public.bib_vista_recordatorios_materiales_vencidos AS
 SELECT id, id_movimiento, colaborador_email, colaborador_nombre, tipo, fecha_limite_devolucion,
    (CURRENT_DATE - fecha_limite_devolucion) AS dias_vencido,
    (SELECT jsonb_agg(jsonb_build_object('nombre', mm.nombre, 'cantidad', mm.cantidad_entregada - mm.cantidad_devuelta, 'unidad', mm.unidad_medida))
       FROM bib_movimiento_materiales mm WHERE mm.movimiento_id = m.id) AS materiales
   FROM bib_movimientos m
  WHERE tipo = ANY (ARRAY['prestamo','asignacion']) AND fecha_devolucion_real IS NULL AND fecha_limite_devolucion IS NOT NULL
    AND fecha_limite_devolucion < CURRENT_DATE AND colaborador_email IS NOT NULL
    AND (ultimo_recordatorio_vencido_en IS NULL OR ultimo_recordatorio_vencido_en < now() - interval '3 days')
    AND bib_recordatorios_activos();

CREATE OR REPLACE VIEW public.bib_vista_recordatorios_libros_vencidos AS
 SELECT id, id_prestamo, prestatario_email, prestatario_nombre, libro_titulo, fecha_limite_devolucion,
    (CURRENT_DATE - fecha_limite_devolucion) AS dias_vencido
   FROM bib_prestamos_libros l
  WHERE es_institucional = false AND fecha_devolucion_real IS NULL AND fecha_limite_devolucion IS NOT NULL
    AND fecha_limite_devolucion < CURRENT_DATE AND prestatario_email IS NOT NULL
    AND (ultimo_recordatorio_vencido_en IS NULL OR ultimo_recordatorio_vencido_en < now() - interval '3 days')
    AND bib_recordatorios_activos();

ALTER VIEW public.bib_vista_recordatorios_pendientes SET (security_invoker = on);
ALTER VIEW public.bib_vista_recordatorios_materiales_vencidos SET (security_invoker = on);
ALTER VIEW public.bib_vista_recordatorios_libros_vencidos SET (security_invoker = on);

-- Datos del mismo día (no es DDL, queda anotado): colaboradores igualados al perfil SST por cédula
-- (nombres «Apellidos Nombres» del perfil; Martha Lucía Contreras y Sergio Mateus vinculados y
-- desactivados por estar retirados). Cargo y área NO se tocaron (Biblioteca usa sus propias áreas).
-- Respaldo: bib_colaboradores_respaldo_20261211 y bib_colaboradores_vinculo_respaldo_20261211.
