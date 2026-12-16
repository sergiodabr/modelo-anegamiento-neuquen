# =============================================================================
#  MODELO DE SUSCEPTIBILIDAD A ANEGAMIENTOS – CIUDAD DE NEUQUÉN
#  Nivel 1: análisis del terreno + escenarios de lluvia por balance de volumen
#
#  Qué hace, en orden:
#   1. Obtiene un modelo de elevación (Copernicus GLO-30 o uno propio, mejor).
#   2. Calcula depresiones (dónde se junta el agua), su profundidad y volumen,
#      la acumulación de flujo (de dónde viene el agua), los cauces, la altura
#      sobre el drenaje más cercano (HAND) y el índice topográfico de humedad (TWI).
#   3. Combina todo en un índice de susceptibilidad de 1 (muy baja) a 5 (muy alta).
#   4. Para cada lluvia de diseño estima qué depresiones se llenan y desbordan.
#   5. Cruza con calles (y si son de tierra), escuelas, centros de salud y la red
#      del COLE (recorridos y paradas).
#   6. Si hay puntos anegados conocidos (observados.csv), mide cuánto acierta.
#   7. Escenarios de río alto (qué queda por debajo del agua) y de obras de desagüe.
#   8. Hacia dónde va el agua: cauces, cuenca de aporte de cada bajo y recorrido desde
#      cualquier punto (puntos_traza.csv). Resumen por barrio oficial.
#   9. Guarda todo en un GeoPackage para abrir en QGIS, más tablas y mapas PNG.
#
#  Cómo usarlo:
#   - Abrí este archivo en RStudio, Session > Set Working Directory > To Source File
#     Location, revisá la sección CONFIGURACIÓN y ejecutá con Source (Ctrl+Shift+S).
#     La primera vez instala lo que falte. Ver README.md.
#   - Tarda entre 3 y 10 minutos según la computadora y la conexión.
#
#  Limitaciones (leer antes de sacar conclusiones):
#   - Con un MDE de 30 m se ven bien los escurrimientos desde las bardas y los bajos
#     grandes, NO los charcos de una cuadra. Copernicus es un modelo de SUPERFICIE:
#     incluye edificios y árboles suavizados. Con curvas de Catastro, un vuelo de dron
#     o LiDAR (cambiar CFG$mde_propio) el resultado mejora muchísimo.
#   - No incluye la red pluvial: los escenarios suponen que los desagües no dan
#     abasto (peor caso). Es un mapa de dónde va el agua, no de dónde falla la obra.
#   - Es un modelo de susceptibilidad para priorizar y validar, no un modelo
#     hidrodinámico (eso es el Nivel 2: HEC-RAS 2D o Iber, usando estas salidas).
#
#  Fuentes: Copernicus DEM GLO-30 (© DLR/Airbus, ESA), © colaboradores de
#  OpenStreetMap (ODbL), red COLE derivada de OSM, AIC (estación Paseo de la Costa).
#  Licencia del código: MIT. Versión 0.1.4.
# =============================================================================

# ----------------------------------------------------------------- CONFIGURACIÓN
CFG <- list(
  # Área de estudio (lon/lat WGS84): ciudad de Neuquén con bardas y ríos
  bbox = c(xmin = -68.34, ymin = -39.04, xmax = -67.93, ymax = -38.84),
  crs  = "EPSG:5344",          # POSGAR 2007 / Argentina faja 2, en metros
  res  = 30,                   # resolución de trabajo (m)

  # MDE propio (GeoTIFF, cualquier sistema de referencia). NULL = descarga Copernicus.
  # Ej.: "datos/mde_catastro_5m.tif"  (con 5 m o menos conviene CFG$res = 5)
  mde_propio = NULL,
  url_copernicus = "https://copernicus-dem-30m.s3.amazonaws.com",  # las hojas se guardan en salida_anegamiento/copernicus

  dir_salida = "salida_anegamiento",
  dir_cole   = "capas_qgis_neuquen",   # carpeta con recorridos.shp y paradas.shp (opcional)
  observados = "observados.csv",       # puntos anegados conocidos (opcional)

  umbral_cauce_km2   = 0.25,  # área de aporte mínima para considerar un cauce
  prof_min_depresion = 0.50,  # profundidad mínima (m) para contar una depresión
  celdas_min_depresion = 4,   # tamaño mínimo de depresión (celdas): 4 x 900 m² = 0,36 ha
  suavizar_mde = TRUE,        # mediana 3x3: quita parte del ruido de edificios y árboles (Copernicus es de superficie)
  radio_urbano_m = 600,       # sin calles de OSM, zona urbana = 600 m alrededor de las paradas del COLE

  # Lluvias de diseño (mm). Las dos primeras ocurrieron en 2026.
  escenarios = data.frame(
    nombre = c("15 mm en 30 min (dic 2026)", "37 mm en una noche (2026)", "60 mm (evento extremo)"),
    mm     = c(15, 37, 60)
  ),
  coef_escorrentia = 0.65,    # fracción de la lluvia que escurre (ciudad mixta)

  # Tormentas medidas por la AIC (archivo que genera el repositorio movilidad-neuquen
  # en data/aic/). Si existe, se suman como escenarios las 3 de mayor total.
  eventos_aic = "paseo_costa_eventos.csv",

  # Pesos del índice (suman 1)
  pesos = c(depresion = 0.35, hand = 0.25, acumulacion = 0.25, twi = 0.15),

  usar_osm = TRUE,            # bajar calles, equipamientos y barrios de OpenStreetMap
  ejido = "datos/ejido_neuquen.geojson",  # límite de la ciudad (OSM): la zona urbana se recorta a este polígono

  # Nivel del río: subidas (m) respecto del nivel del agua que registró el MDE. Cada valor es un escenario
  # "río alto": qué bajos y qué superficie urbana quedan por debajo del agua y no desagotan por gravedad.
  subidas_rio_m = c(1, 2, 3),

  # Obras de desagüe a evaluar (opcional): GeoPackage o shapefile de líneas o puntos con la columna
  # capacidad_m3s. Cada bajo a menos de 30 m de una obra descuenta ese caudal durante la tormenta.
  obras = "obras.gpkg",
  duracion_tormenta_h = 1,

  # Puntos para trazar hacia dónde va el agua y de dónde viene (opcional): CSV con lugar, lat, lon.
  # Si no existe, se usan los puntos de observados.csv que tengan coordenadas.
  puntos_traza = "puntos_traza.csv"
)

# ----------------------------------------------------------------- PAQUETES
# Evita choques con otras instalaciones de PROJ (por ejemplo PostgreSQL/PostGIS o
# versiones viejas de QGIS) que dejan PROJ_LIB apuntando a un proj.db antiguo.
# terra y sf traen su propia base de PROJ: se usa esa.
if (!"terra" %in% loadedNamespaces()) {
  for (v in c("PROJ_LIB", "PROJ_DATA")) if (nzchar(Sys.getenv(v))) Sys.unsetenv(v)
} else if (grepl("postg|postgis", Sys.getenv("PROJ_LIB"), ignore.case = TRUE)) {
  stop("terra ya se cargó con la base de PROJ de PostGIS. Reiniciá R (Session > Restart R) y volvé a correr el script.")
}
paquetes <- c("terra", "sf", "whitebox")
faltan <- paquetes[!vapply(paquetes, requireNamespace, logical(1), quietly = TRUE)]
if (length(faltan)) install.packages(faltan)
suppressPackageStartupMessages({ library(terra); library(sf); library(whitebox) })
if (!whitebox::check_whitebox_binary()) whitebox::install_whitebox()
whitebox::wbt_verbose(FALSE)

msg <- function(...) message(format(Sys.time(), "%H:%M:%S"), "  ", ...)
dir.create(CFG$dir_salida, showWarnings = FALSE, recursive = TRUE)
ruta <- function(x) file.path(CFG$dir_salida, x)
GPKG <- ruta("anegamiento_neuquen.gpkg")
if (file.exists(GPKG)) file.remove(GPKG)
guardar <- function(x, capa) sf::st_write(x, GPKG, layer = capa, quiet = TRUE, append = FALSE)

area_ll <- sf::st_as_sfc(sf::st_bbox(CFG$bbox, crs = 4326))
area    <- sf::st_transform(area_ll, CFG$crs)

# Escenarios con tormentas reales de la estación AIC Paseo de la Costa
if (!is.null(CFG$eventos_aic) && file.exists(CFG$eventos_aic)) {
  ev <- read.csv(CFG$eventos_aic)
  ev <- ev[order(-ev$total_mm), ][seq_len(min(3, nrow(ev))), ]
  if (nrow(ev)) {
    CFG$escenarios <- rbind(CFG$escenarios, data.frame(
      nombre = sprintf("Tormenta %s (AIC: %.1f mm, max %.1f mm/h)", format(as.Date(substr(ev$inicio, 1, 10)), "%d/%m/%Y"), ev$total_mm, ev$max_1h_mm),
      mm = round(ev$total_mm, 1)))
    CFG$escenarios <- CFG$escenarios[!duplicated(CFG$escenarios$mm), ]
    msg("Se sumaron ", nrow(ev), " tormentas medidas por la AIC como escenarios.")
  }
}

# ----------------------------------------------------------------- 1. MDE
# Las hojas de Copernicus se bajan al disco y se verifican antes de usarlas:
# si la conexión se corta, se reintenta y nunca se trabaja con un archivo incompleto.
options(timeout = max(1200, getOption("timeout")))
dir_cop <- ruta("copernicus"); dir.create(dir_cop, showWarnings = FALSE)
hoja_valida <- function(p) file.exists(p) && isTRUE(tryCatch(
  is.finite(global(rast(p), "max", na.rm = TRUE)[1, 1]), error = function(e) FALSE, warning = function(w) FALSE))
bajar_hoja <- function(id, tipo = c("DEM", "WBM")) {
  tipo <- match.arg(tipo)
  sub <- if (tipo == "DEM") sprintf("%s_DEM/%s_DEM.tif", id, id) else sprintf("%s_DEM/AUXFILES/%s_WBM.tif", id, id)
  dest <- file.path(dir_cop, basename(sub))
  if (hoja_valida(dest)) return(dest)
  unlink(dest)   # copia incompleta de una corrida anterior
  for (i in 1:3) {
    msg("  bajando ", basename(sub), if (i > 1) sprintf(" (intento %d)", i) else "")
    tmp <- file.path(dir_cop, sprintf("descarga_%s_%d.tif", format(Sys.time(), "%H%M%OS3"), i))
    ok <- tryCatch({ download.file(paste0(CFG$url_copernicus, "/", sub), tmp, mode = "wb", quiet = TRUE); TRUE },
                   error = function(e) FALSE, warning = function(w) FALSE)
    if (ok && hoja_valida(tmp) && file.rename(tmp, dest)) return(dest)
    unlink(tmp); Sys.sleep(5 * i)
  }
  NULL
}
ids_hojas <- function() {
  b <- CFG$bbox; out <- character()
  for (la in seq(floor(b["ymin"]), floor(b["ymax"]))) for (lo in seq(floor(b["xmin"]), floor(b["xmax"])))
    out <- c(out, sprintf("Copernicus_DSM_COG_10_%s%02d_00_%s%03d_00", ifelse(la < 0, "S", "N"), abs(la), ifelse(lo < 0, "W", "E"), abs(lo)))
  out
}
ext_rec <- function() { b <- CFG$bbox; ext(b["xmin"] - .02, b["xmax"] + .02, b["ymin"] - .02, b["ymax"] + .02) }

obtener_mde <- function() {
  if (!is.null(CFG$mde_propio)) {
    msg("Usando MDE propio: ", CFG$mde_propio)
    r <- rast(CFG$mde_propio)
  } else {
    msg("Obteniendo Copernicus GLO-30 (AWS, acceso libre; la primera vez baja unos 150 MB)…")
    ids <- ids_hojas(); tiles <- list(); faltan <- character()
    for (id in ids) {
      p <- bajar_hoja(id, "DEM")
      if (is.null(p)) { faltan <- c(faltan, id); next }
      t <- tryCatch(crop(rast(p), ext_rec()), error = function(e) NULL)
      if (!is.null(t)) tiles[[length(tiles) + 1]] <- t
    }
    if (length(faltan)) stop("No se pudo bajar completa la hoja ", paste(faltan, collapse = ", "),
                             ". Revisá la conexión y volvé a correr: lo ya bajado se reutiliza.")
    r <- if (length(tiles) > 1) do.call(merge, unname(tiles)) else tiles[[1]]
  }
  plantilla <- rast(ext(vect(area)), res = CFG$res, crs = CFG$crs)
  r <- project(r, plantilla, method = "bilinear")
  names(r) <- "elevacion"
  r
}
mde <- obtener_mde()
if (isTRUE(CFG$suavizar_mde)) {
  mde <- focal(mde, w = 3, fun = "median", na.rm = TRUE, na.policy = "omit"); names(mde) <- "elevacion"
}
writeRaster(mde, ruta("mde.tif"), overwrite = TRUE)

# Máscara de agua (ríos, lagunas): viene con Copernicus (archivo WBM de cada hoja)
agua <- NULL
{
  wb <- list()
  for (id in ids_hojas()) {
    p <- bajar_hoja(id, "WBM")
    t <- if (!is.null(p)) tryCatch(crop(rast(p), ext_rec()), error = function(e) NULL) else NULL
    if (!is.null(t)) wb[[length(wb) + 1]] <- t
  }
  if (!length(wb)) msg("Sin máscara de agua (no se pudo bajar): ríos y lagunas no se excluyen en esta corrida.")
  if (length(wb)) {
    w <- if (length(wb) > 1) do.call(merge, unname(wb)) else wb[[1]]
    agua <- project(w, mde, method = "near") > 0
    msg("Máscara de agua Copernicus aplicada (", round(global(agua, "sum", na.rm = TRUE)[1, 1] * prod(res(mde)) / 1e4), " ha de agua).")
  }
}
msg("MDE listo: ", ncol(mde), " x ", nrow(mde), " celdas de ", CFG$res, " m")

# ----------------------------------------------------------------- 2. HIDROLOGÍA
msg("Procesando hidrología (WhiteboxTools)…")
f <- function(x) normalizePath(ruta(x), mustWork = FALSE)
wbt_breach_depressions_least_cost(dem = f("mde.tif"), output = f("mde_breach.tif"),
                                  dist = 30, fill = TRUE)
wbt_fill_depressions(dem = f("mde.tif"), output = f("mde_lleno.tif"))
wbt_d8_pointer(dem = f("mde_breach.tif"), output = f("d8.tif"))
wbt_d8_flow_accumulation(input = f("mde_breach.tif"), output = f("acumulacion.tif"),
                         out_type = "catchment area")
for (x in c("mde_breach.tif", "mde_lleno.tif", "d8.tif", "acumulacion.tif"))
  if (!file.exists(f(x))) stop("WhiteboxTools no generó ", x, ". Probá whitebox::install_whitebox() y volvé a correr.")

lleno <- rast(f("mde_lleno.tif"))
acum  <- rast(f("acumulacion.tif"))            # m² de cuenca de aporte
prof  <- lleno - mde                            # profundidad de depresión (m)
prof[prof < 0.01] <- 0
names(prof) <- "prof_depresion_m"

cauces <- ifel(acum >= CFG$umbral_cauce_km2 * 1e6, 1, 0)
writeRaster(cauces, f("cauces.tif"), overwrite = TRUE, datatype = "INT1U")
wbt_elevation_above_stream(dem = f("mde_breach.tif"), streams = f("cauces.tif"), output = f("hand.tif"))
hand <- rast(f("hand.tif")); names(hand) <- "hand_m"

# Altura sobre el río (agua de la máscara Copernicus): base de los escenarios de río alto
hand_rio <- NULL
if (!is.null(agua) && global(agua, "sum", na.rm = TRUE)[1, 1] > 0) {
  writeRaster(ifel(agua, 1, 0), f("rios.tif"), overwrite = TRUE, datatype = "INT1U")
  wbt_elevation_above_stream(dem = f("mde_breach.tif"), streams = f("rios.tif"), output = f("altura_sobre_rio.tif"))
  hand_rio <- rast(f("altura_sobre_rio.tif")); names(hand_rio) <- "altura_sobre_rio_m"
}

pend <- terrain(mde, "slope", unit = "radians")
sca  <- acum / CFG$res
twi  <- log(sca / clamp(tan(pend), lower = 0.001, values = TRUE)); names(twi) <- "twi"

writeRaster(prof, f("profundidad_depresiones.tif"), overwrite = TRUE)
writeRaster(twi,  f("twi.tif"), overwrite = TRUE)

# Puntero D8 de WhiteboxTools: 1=NE 2=E 4=SE 8=S 16=SO 32=O 64=NO 128=N
ptr <- rast(f("d8.tif"))
DR <- c("1" = -1, "2" = 0, "4" = 1, "8" = 1, "16" = 1, "32" = 0, "64" = -1, "128" = -1)
DC <- c("1" = 1, "2" = 1, "4" = 1, "8" = 0, "16" = -1, "32" = -1, "64" = -1, "128" = 0)
aguas_abajo <- local({
  cod <- as.character(values(ptr)[, 1]); n <- ncell(ptr); ab <- rep(NA_integer_, n)
  ok <- !is.na(cod) & cod %in% names(DR); cc <- which(ok)
  rc <- rowColFromCell(ptr, cc); r2 <- rc[, 1] + DR[cod[ok]]; c2 <- rc[, 2] + DC[cod[ok]]
  den <- r2 >= 1 & r2 <= nrow(ptr) & c2 >= 1 & c2 <= ncol(ptr)
  ab[cc[den]] <- cellFromRowCol(ptr, r2[den], c2[den]); ab
})
# Cuencas: todas las celdas cuyo flujo llega a cada celda de salida (búsqueda hacia aguas arriba)
cuencas_desde <- function(salidas, etiquetas = seq_along(salidas)) {
  n <- ncell(ptr); lab <- integer(n)
  d <- aguas_abajo; v <- which(!is.na(d))
  cnt <- tabulate(d[v], nbins = n); ini <- c(1L, cumsum(cnt)[-n] + 1L); arr <- v[order(d[v])]
  ok <- !is.na(salidas) & !duplicated(salidas); salidas <- salidas[ok]; etiquetas <- etiquetas[ok]
  lab[salidas] <- etiquetas; frente <- salidas
  while (length(frente)) {
    k <- cnt[frente]; frente <- frente[k > 0]; k <- k[k > 0]
    if (!length(frente)) break
    arriba <- arr[sequence(k, from = ini[frente])]; padre <- rep(frente, k)
    nuevo <- lab[arriba] == 0L
    lab[arriba[nuevo]] <- lab[padre[nuevo]]; frente <- arriba[nuevo]
  }
  out <- rast(ptr); values(out) <- ifelse(lab > 0L, lab, NA); out
}

# ----------------------------------------------------------------- OSM (calles y equipamientos)
msg("Obteniendo calles y equipamientos de OpenStreetMap…")
cache_osm <- ruta("osm_cache.gpkg")
osm <- list()
# Consulta a Overpass probando tres servidores (si uno está saturado, pasa al siguiente)
consultar <- function(q) {
  for (u in c("https://overpass-api.de/api/interpreter", "https://overpass.kumi.systems/api/interpreter",
              "https://maps.mail.ru/osm/tools/overpass/api/interpreter", "https://overpass.private.coffee/api/interpreter")) {
    osmdata::set_overpass_url(u)
    r <- tryCatch(osmdata_sf(q), error = function(e) NULL)
    if (!is.null(r)) return(r)
    Sys.sleep(10)
  }
  NULL
}
if (file.exists(cache_osm)) {
  for (l in st_layers(cache_osm)$name) osm[[l]] <- st_read(cache_osm, l, quiet = TRUE)
} else if (CFG$usar_osm) {
  if (!requireNamespace("osmdata", quietly = TRUE)) install.packages("osmdata")
  library(osmdata)
  bb <- unname(CFG$bbox)
  bajar <- function(key, value, tipo) {
    q <- opq(bbox = bb, timeout = 180)
    q <- if (is.null(value)) add_osm_feature(q, key) else add_osm_feature(q, key, value)
    r <- consultar(q)
    if (is.null(r)) return(NULL)
    if (tipo == "lineas") r$osm_lines else {
      pts <- r$osm_points[!is.na(r$osm_points$name) | !is.na(r$osm_points[[key]]), ]
      pol <- r$osm_polygons; if (!is.null(pol) && nrow(pol)) pol <- st_centroid(pol)
      rbind(pts[, c("osm_id", "name", key)], if (!is.null(pol) && nrow(pol)) pol[, c("osm_id", "name", key)])
    }
  }
  vias <- c("motorway", "trunk", "primary", "secondary", "tertiary", "unclassified",
            "residential", "living_street", "primary_link", "secondary_link", "tertiary_link")
  calles <- bajar("highway", vias, "lineas")
  if (!is.null(calles)) {
    if (!"surface" %in% names(calles)) calles$surface <- NA
    osm$calles <- calles[, c("osm_id", "name", "highway", "surface")]
  }
  esc <- bajar("amenity", c("school", "kindergarten", "college", "university"), "puntos")
  sal <- bajar("amenity", c("hospital", "clinic", "doctors"), "puntos")
  if (!is.null(esc)) { names(esc)[3] <- "tipo"; esc$grupo <- "Educación" }
  if (!is.null(sal)) { names(sal)[3] <- "tipo"; sal$grupo <- "Salud" }
  eq <- rbind(esc, sal)
  if (!is.null(eq)) osm$equipamientos <- eq
  for (l in names(osm)) st_write(osm[[l]], cache_osm, layer = l, quiet = TRUE, append = FALSE)
}
# Barrios oficiales (límites administrativos de nivel 9 en OSM)
if (is.null(osm$barrios) && CFG$usar_osm) {
  if (!requireNamespace("osmdata", quietly = TRUE)) install.packages("osmdata")
  library(osmdata)
  q <- add_osm_feature(add_osm_feature(opq(bbox = unname(CFG$bbox), timeout = 180), "boundary", "administrative"), "admin_level", "9")
  rb <- consultar(q)
  if (!is.null(rb) && !is.null(rb$osm_multipolygons) && nrow(rb$osm_multipolygons)) {
    osm$barrios <- st_make_valid(rb$osm_multipolygons[, c("osm_id", "name")])
    st_write(osm$barrios, cache_osm, layer = "barrios", quiet = TRUE, append = FALSE)
    msg("Barrios descargados: ", nrow(osm$barrios))
  } else msg("No se pudieron bajar los barrios de OpenStreetMap (servidor saturado). Volvé a correr más tarde para tener el resumen por barrio.")
}
# Escuelas y salud: si el caché quedó sin alguno de los dos grupos (descarga fallida), reintentar
grupos_eq <- list("Educación" = c("school", "kindergarten", "college", "university"),
                  "Salud"     = c("hospital", "clinic", "doctors"))
for (g in names(grupos_eq)) if (CFG$usar_osm && (is.null(osm$equipamientos) || !any(osm$equipamientos$tipo %in% grupos_eq[[g]]))) {
  if (!requireNamespace("osmdata", quietly = TRUE)) install.packages("osmdata")
  library(osmdata)
  re <- consultar(add_osm_feature(opq(bbox = unname(CFG$bbox), timeout = 180), "amenity", grupos_eq[[g]]))
  if (!is.null(re) && !is.null(re$osm_points)) {
    pts <- re$osm_points[re$osm_points$amenity %in% grupos_eq[[g]], c("osm_id", "name", "amenity")]
    pol <- re$osm_polygons; if (!is.null(pol) && nrow(pol)) pol <- st_centroid(pol[pol$amenity %in% grupos_eq[[g]], c("osm_id", "name", "amenity")])
    nuevo <- rbind(pts, if (!is.null(pol) && nrow(pol)) pol); names(nuevo)[3] <- "tipo"; nuevo$grupo <- g
    st_geometry(nuevo) <- "geom"
    if (!is.null(osm$equipamientos)) { viejo <- osm$equipamientos[, c("osm_id", "name", "tipo", "grupo")]; st_geometry(viejo) <- "geom" }
    osm$equipamientos <- if (is.null(osm$equipamientos)) nuevo[, c("osm_id", "name", "tipo", "grupo")] else rbind(viejo, nuevo[, c("osm_id", "name", "tipo", "grupo")])
    st_write(osm$equipamientos, cache_osm, layer = "equipamientos", quiet = TRUE, append = FALSE)
    msg(g, ": ", nrow(nuevo), " equipamientos descargados")
  } else msg("No se pudieron bajar los equipamientos de ", tolower(g), " de OpenStreetMap; se reintentará en la próxima corrida.")
}



# Zona urbana: las clases se calculan relativas a la ciudad, no a las bardas despobladas
ejido <- if (!is.null(CFG$ejido) && file.exists(CFG$ejido)) st_union(st_transform(st_read(CFG$ejido, quiet = TRUE), CFG$crs)) else NULL
zona_urb <- NULL
if (!is.null(osm$calles) && nrow(osm$calles) > 100) {
  ca0 <- st_transform(osm$calles, CFG$crs)
  if (!is.null(ejido)) ca0 <- ca0[lengths(st_intersects(ca0, ejido)) > 0, ]
  zona_urb <- st_union(st_buffer(ca0, 100))
} else if (file.exists(file.path(CFG$dir_cole, "paradas.shp"))) {
  zona_urb <- st_union(st_buffer(st_transform(st_read(file.path(CFG$dir_cole, "paradas.shp"), quiet = TRUE), CFG$crs), CFG$radio_urbano_m))
}
if (!is.null(ejido)) zona_urb <- if (is.null(zona_urb)) ejido else st_intersection(zona_urb, ejido)
if (!is.null(zona_urb)) msg("Zona urbana: ", round(as.numeric(st_area(zona_urb)) / 1e6, 1), " km²")
barrios <- NULL
if (!is.null(osm$barrios) && nrow(osm$barrios)) {
  barrios <- st_make_valid(st_transform(osm$barrios, CFG$crs))
  if (!is.null(ejido)) barrios <- barrios[lengths(st_intersects(st_point_on_surface(barrios), ejido)) > 0, ]
  barrios <- barrios[!duplicated(barrios$name) & !is.na(barrios$name), ]
}
urbano <- if (!is.null(zona_urb)) rasterize(vect(zona_urb), mde, touches = TRUE) else mde * 0 + 1

# ----------------------------------------------------------------- 3. ÍNDICE
msg("Calculando índice de susceptibilidad…")
reesc <- function(x, q = c(.05, .99)) {
  v <- quantile(values(x, na.rm = TRUE), q, names = FALSE)
  clamp((x - v[1]) / max(v[2] - v[1], 1e-9), 0, 1)
}
i_dep  <- clamp(prof / 1, 0, 1)                 # 1 m o más de profundidad = máximo
i_hand <- 1 - clamp(hand / 10, 0, 1)            # cerca del drenaje = más susceptible
i_acum <- reesc(log10(acum + 1))
i_twi  <- reesc(twi)
p <- CFG$pesos / sum(CFG$pesos)
indice <- p["depresion"] * i_dep + p["hand"] * i_hand + p["acumulacion"] * i_acum + p["twi"] * i_twi
indice <- focal(indice, w = 3, fun = "mean", na.rm = TRUE, na.policy = "omit")  # suaviza el ruido del MDE
if (!is.null(agua)) indice <- mask(indice, agua, maskvalues = TRUE)              # ríos y lagunas fuera
names(indice) <- "indice"
v_urb <- values(mask(indice, urbano), na.rm = TRUE)
cortes <- quantile(v_urb, c(0, .5, .75, .9, .97, 1), names = FALSE)
cortes[1] <- min(cortes[1], global(indice, "min", na.rm = TRUE)[1, 1]); cortes[6] <- max(cortes[6], global(indice, "max", na.rm = TRUE)[1, 1])
cortes[1] <- cortes[1] - 1e-6; cortes[6] <- cortes[6] + 1e-6
clase <- classify(indice, cbind(cortes[-6], cortes[-1], 1:5)); names(clase) <- "clase"
writeRaster(indice, f("indice_susceptibilidad.tif"), overwrite = TRUE)
writeRaster(clase,  f("clase_susceptibilidad.tif"), overwrite = TRUE, datatype = "INT1U")

ETQ <- c("Muy baja", "Baja", "Media", "Alta", "Muy alta")
COL <- c("#2b3a42", "#3f7f8f", "#e9c46a", "#f4845f", "#d62828")
sus_pol <- st_as_sf(as.polygons(clase, dissolve = TRUE))
sus_pol$categoria <- ETQ[sus_pol$clase]; sus_pol$color <- COL[sus_pol$clase]
sus_pol$area_km2 <- round(as.numeric(st_area(sus_pol)) / 1e6, 2)
guardar(sus_pol, "susceptibilidad")

# ----------------------------------------------------------------- 4. DEPRESIONES Y ESCENARIOS
msg("Delimitando depresiones y evaluando escenarios de lluvia…")
mask_dep <- ifel(prof >= CFG$prof_min_depresion, 1, NA)
if (!is.null(agua)) mask_dep <- mask(mask_dep, agua, maskvalues = TRUE)
parches  <- patches(mask_dep, directions = 8)
if (all(is.na(values(parches)))) {
  dep <- st_sf(id = integer(), geometry = st_sfc(crs = CFG$crs))
} else {
  celda <- prod(res(mde))
  z_area <- zonal(mask_dep, parches, "sum", na.rm = TRUE)
  z_prof <- zonal(prof, parches, "max", na.rm = TRUE)
  z_vol  <- zonal(prof, parches, "sum", na.rm = TRUE)
  z_acum <- zonal(acum, parches, "max", na.rm = TRUE)
  tab <- data.frame(id = z_area[, 1], celdas = z_area[, 2], prof_max_m = round(z_prof[, 2], 2),
                    volumen_m3 = round(z_vol[, 2] * celda), aporte_ha = round(z_acum[, 2] / 1e4, 1))
  tab <- tab[tab$celdas >= CFG$celdas_min_depresion, ]
  tab$area_ha <- round(tab$celdas * celda / 1e4, 2)
  zu <- zonal(urbano, parches, "max", na.rm = TRUE)
  tab$urbana <- tab$id %in% zu[!is.na(zu[, 2]) & zu[, 2] > 0, 1]
  for (k in seq_len(nrow(CFG$escenarios))) {
    mm <- CFG$escenarios$mm[k]
    vol_in <- mm / 1000 * tab$aporte_ha * 1e4 * CFG$coef_escorrentia
    tab[[sprintf("llenado_%smm", mm)]] <- round(vol_in / pmax(tab$volumen_m3, 1), 2)
  }
  tab$sobre_cauce <- tab$aporte_ha >= CFG$umbral_cauce_km2 * 100   # pozo en un cauce: se llena con cualquier lluvia
  tab$mm_para_llenar <- round(tab$volumen_m3 / (pmax(tab$aporte_ha, tab$area_ha) * 1e4 * CFG$coef_escorrentia) * 1000, 1)
  if (!is.null(hand_rio)) {
    zr <- zonal(hand_rio, parches, "min", na.rm = TRUE)
    tab$altura_sobre_rio_m <- round(zr[match(tab$id, zr[, 1]), 2], 2)
    for (h in CFG$subidas_rio_m) tab[[sprintf("bajo_rio_%sm", h)]] <- !is.na(tab$altura_sobre_rio_m) & tab$altura_sobre_rio_m < h
  }
  dep <- st_as_sf(as.polygons(parches, dissolve = TRUE))
  names(dep)[1] <- "id"
  dep <- merge(dep, tab, by = "id")
  dep <- dep[order(dep$mm_para_llenar), ]
}

# Obras de desagüe (opcional): con y sin obras
obras <- NULL
if (!is.null(CFG$obras) && file.exists(CFG$obras) && nrow(dep)) {
  obras <- st_transform(st_read(CFG$obras, quiet = TRUE), CFG$crs)
  if (!"capacidad_m3s" %in% names(obras)) stop("La capa de obras necesita la columna capacidad_m3s")
  cerca <- st_is_within_distance(dep, obras, 30)
  dep$obra_m3s <- vapply(cerca, function(i) sum(obras$capacidad_m3s[i], na.rm = TRUE), numeric(1))
  for (k in seq_len(nrow(CFG$escenarios))) {
    mm <- CFG$escenarios$mm[k]
    vin  <- mm / 1000 * dep$aporte_ha * 1e4 * CFG$coef_escorrentia
    vout <- dep$obra_m3s * CFG$duracion_tormenta_h * 3600
    dep[[sprintf("llenado_%smm_con_obras", mm)]] <- round(pmax(vin - vout, 0) / pmax(dep$volumen_m3, 1), 2)
  }
  msg("Obras evaluadas: ", nrow(obras), " elementos; ", sum(dep$obra_m3s > 0), " bajos con obra a menos de 30 m.")
}

# Cuenca de aporte de cada bajo urbano: qué parte de la ciudad desagota hacia él
cuencas <- NULL
du0 <- if (nrow(dep)) dep[dep$urbana, ] else dep
if (nrow(du0)) {
  ex <- terra::extract(acum, vect(du0), cells = TRUE, xy = TRUE)
  ex <- ex[!is.na(ex[, 2]), ]
  boca <- do.call(rbind, lapply(split(ex, ex$ID), function(d) d[which.max(d[, 2]), ]))
  bocas <- st_as_sf(data.frame(id_bajo = du0$id[boca$ID], x = boca$x, y = boca$y), coords = c("x", "y"), crs = CFG$crs)
  cu <- cuencas_desde(boca$cell, seq_len(nrow(boca)))
  writeRaster(cu, f("cuencas_bajos.tif"), overwrite = TRUE, datatype = "INT4U")
  if (!all(is.na(values(cu)))) {
    vcu <- as.polygons(cu, dissolve = TRUE); cuencas <- st_as_sf(vcu); cuencas$n <- as.integer(values(vcu)[, 1])
    cuencas$id_bajo <- bocas$id_bajo[cuencas$n]
    cuencas$area_ha <- round(as.numeric(st_area(cuencas)) / 1e4, 1)
    cuencas <- cuencas[, c("id_bajo", "area_ha")]
    guardar(cuencas, "cuencas_de_los_bajos")
  }
}
guardar(dep, "depresiones")

# Resumen por escenario
res_esc <- do.call(rbind, lapply(seq_len(nrow(CFG$escenarios)), function(k) {
  mm <- CFG$escenarios$mm[k]; col <- sprintf("llenado_%smm", mm)
  llenas <- if (nrow(dep)) dep[[col]] >= 1 else logical()
  u <- if (nrow(dep)) dep$urbana else logical()
  data.frame(escenario = CFG$escenarios$nombre[k], mm = mm,
             desbordan_zona_urbana = sum(llenas & u),
             area_anegable_urbana_ha = round(sum(dep$area_ha[llenas & u]), 1),
             depresiones_urbanas = sum(u),
             desbordan_total = sum(llenas), depresiones_total = nrow(dep),
             desbordan_urbana_con_obras = if (!is.null(obras)) sum(dep[[paste0(col, "_con_obras")]] >= 1 & u) else NA)
}))
write.csv(res_esc, ruta("resumen_escenarios.csv"), row.names = FALSE, fileEncoding = "UTF-8")

# ----------------------------------------------------------------- 4b. HACIA DÓNDE VA EL AGUA
msg("Vectorizando cauces y trazando recorridos del agua…")
celdas_c <- which(values(cauces)[, 1] == 1)
if (length(celdas_c)) {
  cod <- as.character(values(ptr)[celdas_c, 1]); okc <- cod %in% names(DR)
  rc <- rowColFromCell(cauces, celdas_c[okc]); cd <- cod[okc]
  r2 <- rc[, 1] + DR[cd]; c2 <- rc[, 2] + DC[cd]
  dentro <- r2 >= 1 & r2 <= nrow(cauces) & c2 >= 1 & c2 <= ncol(cauces)
  a <- xyFromCell(cauces, celdas_c[okc][dentro]); b <- xyFromCell(cauces, cellFromRowCol(cauces, r2[dentro], c2[dentro]))
  segs <- lapply(seq_len(nrow(a)), function(i) rbind(a[i, ], b[i, ]))
  lc <- st_cast(st_line_merge(st_sfc(st_multilinestring(segs), crs = CFG$crs)), "LINESTRING")
  cauces_v <- st_sf(geometry = lc)
  cauces_v$aporte_ha <- round(terra::extract(acum, vect(cauces_v), fun = max, na.rm = TRUE)[, 2] / 1e4, 1)
  cauces_v$largo_m <- round(as.numeric(st_length(cauces_v)))
  cauces_v$urbano <- if (!is.null(zona_urb)) lengths(st_intersects(cauces_v, zona_urb)) > 0 else TRUE
  guardar(cauces_v, "cauces")
}

# Recorrido aguas abajo desde un punto, siguiendo el puntero D8
es_agua <- if (!is.null(agua)) values(agua)[, 1] == 1 else NULL
traza_abajo <- function(x, y, max_pasos = 20000) {
  cel <- cellFromXY(ptr, cbind(x, y)); if (is.na(cel)) return(NULL)
  camino <- cel
  for (i in seq_len(max_pasos)) {
    nueva <- aguas_abajo[camino[length(camino)]]
    if (is.na(nueva) || nueva %in% camino) break
    camino <- c(camino, nueva)
    if (!is.null(es_agua) && isTRUE(es_agua[nueva])) break   # llegó al río
  }
  if (length(camino) < 2) return(NULL)
  st_linestring(xyFromCell(ptr, camino))
}
pts_tr <- NULL
for (fte in c(CFG$puntos_traza, CFG$observados)) if (is.null(pts_tr) && !is.null(fte) && file.exists(fte)) {
  pt <- read.csv(fte, encoding = "UTF-8"); pt <- pt[!is.na(pt$lat) & !is.na(pt$lon), ]
  if (nrow(pt)) pts_tr <- st_transform(st_as_sf(pt, coords = c("lon", "lat"), crs = 4326), CFG$crs)
}
if (!is.null(pts_tr) && nrow(pts_tr)) {
  xy <- st_coordinates(pts_tr)
  geoms <- lapply(seq_len(nrow(xy)), function(i) traza_abajo(xy[i, 1], xy[i, 2]))
  okt <- !vapply(geoms, is.null, logical(1))
  if (any(okt)) {
    tr <- st_sf(lugar = pts_tr$lugar[okt], geometry = st_sfc(geoms[okt], crs = CFG$crs))
    tr$largo_m <- round(as.numeric(st_length(tr)))
    fin <- st_line_sample(tr, sample = 1)
    tr$termina_en <- ifelse(!is.null(agua) & !is.na(terra::extract(agua, vect(st_cast(fin, "POINT")))[, 2]) &
                              terra::extract(agua, vect(st_cast(fin, "POINT")))[, 2] == 1, "río o laguna",
                            ifelse(lengths(st_intersects(st_cast(fin, "POINT"), st_buffer(dep, 30))) > 0, "un bajo (se acumula)", "otro destino / borde"))
    guardar(tr, "recorrido_del_agua")
  }
  cp <- cuencas_desde(cellFromXY(ptr, xy), seq_len(nrow(xy)))
  {
    if (!all(is.na(values(cp)))) {
      vcp <- as.polygons(cp, dissolve = TRUE); cps <- st_as_sf(vcp); cps$n <- as.integer(values(vcp)[, 1])
      cps$lugar <- pts_tr$lugar[cps$n]; cps$area_ha <- round(as.numeric(st_area(cps)) / 1e4, 1)
      guardar(cps[, c("lugar", "area_ha")], "de_donde_viene_el_agua")
    }
  }
}

# Escenarios de río alto: superficie urbana por debajo del nivel del río
res_rio <- NULL
if (!is.null(hand_rio)) {
  hr_u <- mask(hand_rio, urbano)
  res_rio <- do.call(rbind, lapply(CFG$subidas_rio_m, function(h) {
    bajo <- ifel(hr_u < h, 1, NA)
    ha <- global(bajo, "sum", na.rm = TRUE)[1, 1] * prod(res(mde)) / 1e4
    if (ha > 0) {
      pol <- st_as_sf(as.polygons(bajo, dissolve = TRUE)); pol$subida_m <- h
      guardar(pol[, "subida_m"], sprintf("bajo_cota_rio_%sm", h))
    }
    data.frame(subida_rio_m = h, superficie_urbana_ha = round(ha, 1),
               bajos_urbanos_afectados = if (nrow(dep) && sprintf("bajo_rio_%sm", h) %in% names(dep)) sum(dep[[sprintf("bajo_rio_%sm", h)]] & dep$urbana) else NA)
  }))
}

# ----------------------------------------------------------------- 5. EXPOSICIÓN
msg("Cruzando con calles, equipamientos y el COLE…")
clase_en <- function(geom, buf = 0) {
  g <- if (buf > 0) st_buffer(geom, buf) else geom
  terra::extract(clase, vect(g), fun = max, na.rm = TRUE)[, 2]
}
cerca_dep <- function(geom, d = 50) {
  if (!nrow(dep)) return(rep(NA_real_, length(st_geometry(geom))))
  idx <- st_nearest_feature(geom, dep)
  dist <- as.numeric(st_distance(geom, dep[idx, ], by_element = TRUE))
  ifelse(dist <= d, dep$mm_para_llenar[idx], NA_real_)
}

if (!is.null(osm$calles)) {
  ca <- st_transform(osm$calles, CFG$crs)
  ca <- ca[lengths(st_intersects(ca, if (!is.null(zona_urb)) zona_urb else area)) > 0, ]
  ca$clase_max <- clase_en(ca, 10)
  ca$de_tierra <- ca$surface %in% c("unpaved", "dirt", "ground", "gravel", "sand", "earth", "compacted", "fine_gravel")
  ca$dep_mm    <- cerca_dep(ca, 15)
  ca$largo_m   <- round(as.numeric(st_length(ca)))
  ca$prioridad <- (ca$clase_max >= 4) * 2 + ca$de_tierra + !is.na(ca$dep_mm)
  guardar(ca, "calles")
  # Ranking: metros de cada calle que pasan DENTRO de zonas de susceptibilidad alta o muy alta
  # (no el largo total del tramo, que inflaba rutas largas)
  alta <- st_union(st_make_valid(st_as_sf(as.polygons(ifel(clase >= 4, 1, NA)))))
  rk <- ca[!is.na(ca$name) & !grepl("^sin nombre$", ca$name, ignore.case = TRUE) & ca$clase_max >= 4, c("name", "highway", "de_tierra", "dep_mm")]
  if (nrow(rk)) {
    rk <- suppressWarnings(st_intersection(rk, alta))
    rk$m_en_alta <- as.numeric(st_length(rk))
    rk <- st_drop_geometry(rk)
    out <- data.frame(name = sort(unique(rk$name)))
    out$m_en_zona_alta <- round(tapply(rk$m_en_alta, rk$name, sum)[out$name])
    out$m_de_tierra    <- round(tapply(rk$m_en_alta * rk$de_tierra, rk$name, sum)[out$name])
    out$junto_a_bajo   <- as.vector(tapply(!is.na(rk$dep_mm), rk$name, any)[out$name])
    out$es_ruta        <- as.vector(tapply(rk$highway %in% c("motorway", "trunk", "primary") & grepl("^Ruta", rk$name), rk$name, any)[out$name])
    out <- out[out$m_en_zona_alta >= 30, ]
    write.csv(out[order(-out$m_en_zona_alta), ], ruta("calles_mas_expuestas.csv"), row.names = FALSE, fileEncoding = "UTF-8")
  }
}
if (!is.null(osm$equipamientos) && nrow(osm$equipamientos)) {
  eq <- st_transform(osm$equipamientos, CFG$crs)
  eq <- eq[lengths(st_intersects(eq, if (!is.null(ejido)) ejido else area)) > 0, ]
  eq$clase <- clase_en(eq, 30); eq$dep_mm <- cerca_dep(eq, 50)
  guardar(eq, "equipamientos")
}

# Red COLE
rec_f <- file.path(CFG$dir_cole, "recorridos.shp"); par_f <- file.path(CFG$dir_cole, "paradas.shp")
if (file.exists(rec_f) && file.exists(par_f)) {
  rec <- st_transform(st_read(rec_f, quiet = TRUE), CFG$crs)
  par <- st_transform(st_read(par_f, quiet = TRUE), CFG$crs)
  par$clase  <- clase_en(par, 30)
  par$dep_mm <- cerca_dep(par, 50)
  if (!is.null(hand_rio)) par$altura_sobre_rio_m <- round(terra::extract(hand_rio, vect(par))[, 2], 2)
  guardar(par, "paradas_cole")
  alta <- st_union(sus_pol[sus_pol$clase >= 4, ])
  rec$rid <- seq_len(nrow(rec))
  inter <- suppressWarnings(st_intersection(rec[, "rid"], alta))
  km_i <- if (nrow(inter)) tapply(as.numeric(st_length(inter)), inter$rid, sum) / 1000 else numeric()
  rec$km_expuestos <- round(ifelse(as.character(rec$rid) %in% names(km_i), km_i[as.character(rec$rid)], 0), 2)
  rec$pct_expuesto <- round(100 * rec$km_expuestos / pmax(rec$km, 0.01), 1)
  guardar(rec, "recorridos_cole")
  rl <- aggregate(cbind(km, km_expuestos) ~ linea, st_drop_geometry(rec), sum)
  ex <- st_drop_geometry(par)[!is.na(par$clase) & par$clase >= 4 | !is.na(par$dep_mm), ]
  exl <- if (nrow(ex)) table(unlist(strsplit(ex$lineas, " "))) else table(character())
  rl$paradas_expuestas <- as.integer(ifelse(rl$linea %in% names(exl), exl[rl$linea], 0))
  rl$pct_km_expuesto <- round(100 * rl$km_expuestos / rl$km, 1)
  rl <- rl[order(-rl$pct_km_expuesto), ]
  write.csv(rl, ruta("lineas_cole_expuestas.csv"), row.names = FALSE, fileEncoding = "UTF-8")
} else msg("No encontré la red COLE en ", CFG$dir_cole, " (opcional).")

if (!is.null(res_rio)) {
  if (exists("par") && "altura_sobre_rio_m" %in% names(par))
    res_rio$paradas_cole_afectadas <- vapply(res_rio$subida_rio_m, function(h) sum(par$altura_sobre_rio_m < h, na.rm = TRUE), numeric(1))
  write.csv(res_rio, ruta("resumen_rio_alto.csv"), row.names = FALSE, fileEncoding = "UTF-8")
}

# Resumen por barrio
if (!is.null(barrios) && nrow(barrios)) {
  b <- barrios[, "name"]; names(b)[1] <- "barrio"
  c1 <- sprintf("llenado_%smm", CFG$escenarios$mm[1])
  du <- if (nrow(dep)) dep[dep$urbana, ] else dep
  if (nrow(du)) {
    jb <- st_join(st_point_on_surface(du), b)
    agg <- function(v) tapply(v, jb$barrio, sum, na.rm = TRUE)
    b$bajos <- as.integer(agg(rep(1, nrow(jb)))[b$barrio]); b$bajos_ha <- round(agg(jb$area_ha)[b$barrio], 1)
    b$desbordan_1er_escenario <- as.integer(agg(jb[[c1]] >= 1)[b$barrio])
  }
  if (exists("ca")) {
    cb <- st_join(st_point_on_surface(ca[ca$clase_max >= 4, ]), b)
    b$km_calles_alta <- round(tapply(cb$largo_m, cb$barrio, sum, na.rm = TRUE)[b$barrio] / 1000, 2)
  }
  if (exists("par")) {
    pb <- st_join(par, b)
    b$paradas_expuestas <- as.integer(tapply(!is.na(pb$clase) & pb$clase >= 4 | !is.na(pb$dep_mm), pb$barrio, sum)[b$barrio])
  }
  if (!is.null(hand_rio)) {
    h2 <- CFG$subidas_rio_m[min(2, length(CFG$subidas_rio_m))]
    b[[sprintf("ha_bajo_rio_%sm", h2)]] <- round(terra::extract(ifel(hand_rio < h2, 1, 0), vect(b), fun = sum, na.rm = TRUE)[, 2] * prod(res(mde)) / 1e4, 1)
  }
  for (nm in setdiff(names(b), c("barrio", "geometry"))) b[[nm]][is.na(b[[nm]])] <- 0
  guardar(b, "barrios")
  bt <- st_drop_geometry(b); bt <- bt[order(-bt[[if ("bajos_ha" %in% names(bt)) "bajos_ha" else names(bt)[2]]]), ]
  write.csv(bt, ruta("resumen_barrios.csv"), row.names = FALSE, fileEncoding = "UTF-8")
}

# ----------------------------------------------------------------- 6. VALIDACIÓN
if (file.exists(CFG$observados)) {
  ob <- read.csv(CFG$observados, encoding = "UTF-8")
  if (any(is.na(ob$lat)) && !requireNamespace("tidygeocoder", quietly = TRUE))
    msg("Hay lugares sin coordenadas: instalá 'tidygeocoder' para ubicarlos solos o completá lat/lon a mano.")
  if (any(is.na(ob$lat)) && requireNamespace("tidygeocoder", quietly = TRUE)) {
    sin <- is.na(ob$lat)
    vb <- paste(CFG$bbox[c("xmin", "ymax", "xmax", "ymin")], collapse = ",")
    g <- tidygeocoder::geo(address = paste(ob$lugar[sin], "Neuquén, Argentina", sep = ", "), method = "osm", quiet = TRUE,
                           custom_query = list(viewbox = vb, bounded = 1))
    ob$lat[sin] <- g$lat; ob$lon[sin] <- g$long
  }
  ob <- ob[!is.na(ob$lat), ]
  fuera <- ob$lon < CFG$bbox["xmin"] | ob$lon > CFG$bbox["xmax"] | ob$lat < CFG$bbox["ymin"] | ob$lat > CFG$bbox["ymax"]
  if (any(fuera)) msg("Descarto ", sum(fuera), " punto(s) observados fuera del área: ", paste(ob$lugar[fuera], collapse = ", "))
  ob <- ob[!fuera, ]
  if (nrow(ob)) {
    obs <- st_transform(st_as_sf(ob, coords = c("lon", "lat"), crs = 4326), CFG$crs)
    obs$clase_30m <- clase_en(obs, 30)
    obs$dep_60m <- !is.na(cerca_dep(obs, 60))
    obs$acierto <- (obs$clase_30m >= 4) | obs$dep_60m
    set.seed(1)
    azar_pts <- st_sample(area, 1000)
    azar_pts <- if (!is.null(zona_urb)) st_sample(zona_urb, 1000) else azar_pts
    az <- st_sf(geometry = azar_pts)
    azar <- mean((clase_en(az, 30) >= 4) | !is.na(cerca_dep(az, 60)), na.rm = TRUE)
    guardar(obs, "observados")
    msg(sprintf("Validación: %d de %d puntos observados (%.0f %%) caen en susceptibilidad alta o muy alta o junto a un bajo. Al azar sería %.0f %%.",
                sum(obs$acierto, na.rm = TRUE), nrow(obs), 100 * mean(obs$acierto, na.rm = TRUE), 100 * azar))
    write.csv(data.frame(puntos = nrow(obs), aciertos = sum(obs$acierto, na.rm = TRUE),
                         tasa_acierto = round(mean(obs$acierto, na.rm = TRUE), 3), tasa_al_azar = round(azar, 3)),
              ruta("validacion.csv"), row.names = FALSE)
  }
}

# ----------------------------------------------------------------- 7. MAPA Y CIERRE
png(ruta("mapa_susceptibilidad.png"), 2000, 1400, res = 180)
plot(clase, col = COL, type = "classes", levels = ETQ, mar = c(2, 2, 3, 8),
     main = paste0("Susceptibilidad a anegamientos - Neuqu\u00e9n (nivel 1, MDE ", CFG$res, " m)"))
if (exists("rec")) plot(vect(rec), add = TRUE, col = "#ffffff99", lwd = .6)
if (nrow(dep)) plot(vect(dep[dep$mm_para_llenar <= 15, ]), add = TRUE, border = "#00e5ff", lwd = 1.2)
dev.off()

# Mapa de la zona urbana: bajos que se llenan con la primera y la segunda lluvia de diseño
if (!is.null(zona_urb) && nrow(dep) && any(dep$urbana)) {
  e <- ext(vect(st_buffer(zona_urb, 500)))
  hs <- shade(terrain(mde, "slope", unit = "radians"), terrain(mde, "aspect", unit = "radians"), 40, 315)
  c1 <- sprintf("llenado_%smm", CFG$escenarios$mm[1]); c2 <- sprintf("llenado_%smm", CFG$escenarios$mm[2])
  du <- dep[dep$urbana, ]
  du$c <- ifelse(du[[c1]] >= 1, 2, ifelse(du[[c2]] >= 1, 1, NA)); du <- du[!is.na(du$c), ]
  png(ruta("mapa_bajos_urbanos.png"), 2200, 1300, res = 170)
  plot(crop(hs, e), col = grey(0:100 / 100), legend = FALSE, axes = FALSE, mar = c(1, 1, 3, 1),
       main = sprintf("Bajos que se llenan con %s mm (rojo) y %s mm (naranja) - zona urbana", CFG$escenarios$mm[1], CFG$escenarios$mm[2]))
  plot(crop(ifel(clase >= 4, 1, NA), e), col = "#ffd16688", add = TRUE, legend = FALSE)
  if (!is.null(ejido)) plot(vect(ejido), add = TRUE, border = "#333333", lwd = 1.2)
  if (exists("rec")) plot(vect(rec), add = TRUE, col = "#2b7bba", lwd = .6)
  if (nrow(du)) plot(rasterize(vect(du), crop(mde, e), field = "c"), col = c("#f4845f", "#d62828"), add = TRUE, legend = FALSE)
  dev.off()
}

msg("Listo. Resultados en ", normalizePath(CFG$dir_salida))
print(res_esc)
if (!is.null(res_rio)) print(res_rio)
