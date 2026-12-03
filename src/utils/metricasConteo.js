export function crearSesionMetricasConteo() {
  return {
    iniciadoMs: Date.now(),
    activoId: null,
    seleccionadoId: null,
    items: {}
  }
}

function iniciarSegmento(sesion, id, sku) {
  if (!sesion || !id || String(sesion.seleccionadoId) !== String(id)) return
  if (sesion.activoId && String(sesion.activoId) !== String(id)) detenerItem(sesion, sesion.activoId)
  const item = sesion.items[id] || (sesion.items[id] = { sku: String(sku || ''), tiempoMs: 0, segmentoInicioMs: null })
  item.sku = String(sku || item.sku || '')
  if (!item.segmentoInicioMs) item.segmentoInicioMs = Date.now()
  sesion.activoId = id
}

function detenerItem(sesion, id, ahora = Date.now()) {
  const item = sesion?.items?.[id]
  if (!item?.segmentoInicioMs) return
  item.tiempoMs += Math.max(0, ahora - item.segmentoInicioMs)
  item.segmentoInicioMs = null
  if (sesion.activoId === id) sesion.activoId = null
}

export function activarItemMedido(sesion, id, sku) {
  if (!sesion || !id) return
  if (sesion.activoId && String(sesion.activoId) !== String(id)) detenerItem(sesion, sesion.activoId)
  sesion.seleccionadoId = id
  iniciarSegmento(sesion, id, sku)
}

export function registrarEventoItem(sesion, id, sku, evento) {
  if (!sesion || !id || !evento) return
  const item = sesion.items[id] || (sesion.items[id] = { sku: String(sku || ''), tiempoMs: 0, segmentoInicioMs: null })
  item.sku = String(sku || item.sku || '')

  if (evento.tipo === 'cantidad' || evento.tipo === 'iniciar' || evento.tipo === 'agregar') {
    iniciarSegmento(sesion, id, sku)
    return
  }

  if (evento.tipo === 'confirmar') {
    const valores = Array.isArray(evento.valores) ? evento.valores : []
    const completo = valores.length && valores.every(valor =>
      valor !== '' && valor !== null && valor !== undefined && Number.isFinite(Number(valor))
    )
    if (completo && String(sesion.seleccionadoId) === String(id)) detenerItem(sesion, id)
    return
  }

  if (evento.tipo === 'eliminar' && sesion.activoId === id) detenerItem(sesion, id)
}

export function detenerItemActivo(sesion) {
  if (!sesion) return
  if (sesion.activoId) detenerItem(sesion, sesion.activoId)
  sesion.seleccionadoId = null
}

export function finalizarSesionMetricasConteo(sesion, lineasMedidas) {
  const finalizadoMs = Date.now()
  if (sesion?.activoId) detenerItem(sesion, sesion.activoId, finalizadoMs)
  const items = Object.entries(sesion?.items || [])
    .filter(([, item]) => item.tiempoMs > 0)
    .map(([detalleId, item]) => ({
      detalle_id: Number(detalleId),
      sku: item.sku,
      duracion_ms: Math.round(item.tiempoMs)
    }))
  return {
    iniciadoEn: new Date(sesion?.iniciadoMs || finalizadoMs).toISOString(),
    finalizadoEn: new Date(finalizadoMs).toISOString(),
    duracionMs: Math.max(0, finalizadoMs - (sesion?.iniciadoMs || finalizadoMs)),
    lineasMedidas: Math.max(0, Number(lineasMedidas) || 0),
    items
  }
}
