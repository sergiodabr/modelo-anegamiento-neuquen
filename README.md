# Modelo abierto de susceptibilidad a anegamientos – Neuquén (nivel 1)

Script reproducible en R que estima dónde se junta y por dónde corre el agua de lluvia en la ciudad de Neuquén. Evalúa escenarios de lluvia, de río alto y de obras de desagüe, y los cruza con calles, escuelas, centros de salud, barrios y la red de transporte público COLE. Todo sale en un GeoPackage para abrir en QGIS.

> **Estado: nivel 1, sin validación de campo.** Es un modelo de susceptibilidad basado en el terreno, útil para priorizar y para orientar la validación. No es un modelo hidrodinámico ni reemplaza un estudio hidrológico.

## Requisitos
- R 4.2 o más nuevo y RStudio.
- Internet la primera vez: el script instala `terra`, `sf`, `whitebox` y `osmdata`, baja WhiteboxTools, el MDE Copernicus GLO-30 con su máscara de agua y datos de OpenStreetMap (calles, escuelas, salud, barrios).
- Opcional: `tidygeocoder`, para ubicar lugares de `observados.csv` sin coordenadas.

## Uso
1. Abrí `modelo_anegamiento_neuquen.R` en RStudio.
2. *Session → Set Working Directory → To Source File Location*.
3. Revisá la sección **CONFIGURACIÓN** y ejecutá con **Source** (Ctrl+Shift+S).
4. Abrí `salida_anegamiento/anegamiento_neuquen.gpkg` en QGIS.

Para fijar las versiones de los paquetes, corré una vez `preparar_entorno.R`, que genera `renv.lock`. Quien clone el repositorio ejecuta `renv::restore()`.

## Entradas opcionales
| Archivo | Para qué | Formato |
|---|---|---|
| `observados.csv` | Validación | `lugar,lat,lon,fecha,fuente`. Coordenadas exactas de cada anegamiento: en Google Maps, clic derecho sobre la esquina. No uses nombres de barrio. |
| `puntos_traza.csv` | Recorrido del agua y área de aporte de cada punto | `lugar,lat,lon` (si está vacío se usan los observados) |
| `obras.gpkg` | Escenario con obras de desagüe | Copiá `plantillas/obras_plantilla.gpkg`, dibujá líneas o puntos en QGIS y completá `capacidad_m3s` |
| `paseo_costa_eventos.csv` | Tormentas reales como escenarios | Lo genera el archivador de la AIC del repositorio `movilidad-neuquen` (`data/aic/`) |
| MDE propio | Mejor terreno (Catastro, dron, LiDAR) | GeoTIFF en `CFG$mde_propio`; con 5 m o menos bajá `CFG$res` |

## Salidas (`salida_anegamiento/`)
**GeoPackage `anegamiento_neuquen.gpkg`:**
| Capa | Contenido |
|---|---|
| `susceptibilidad` | Clases 1 a 5, relativas a la zona urbana (campo `color`) |
| `depresiones` | Bajos: profundidad, volumen, área de aporte, `llenado_XXmm` (>1 = desborda), `mm_para_llenar`, `urbana`, `sobre_cauce`, `altura_sobre_rio_m`, `bajo_rio_Xm`, y con obras `llenado_XXmm_con_obras` |
| `cuencas_de_los_bajos` | Qué parte de la ciudad drena hacia cada bajo urbano |
| `cauces` | Escurrimientos principales con su área de aporte |
| `recorrido_del_agua` | Desde cada punto de `puntos_traza.csv`: por dónde va el agua y dónde termina (río, un bajo u otro destino) |
| `de_donde_viene_el_agua` | Área que aporta agua a cada punto |
| `bajo_cota_rio_Xm` | Superficie urbana por debajo del río si sube X m |
| `calles`, `equipamientos`, `paradas_cole`, `recorridos_cole` | Exposición |
| `barrios` | Resumen por barrio oficial |
| `observados` | Puntos de validación con `acierto` |

**Tablas:** `resumen_escenarios.csv`, `resumen_rio_alto.csv`, `resumen_barrios.csv`, `lineas_cole_expuestas.csv`, `calles_mas_expuestas.csv`, `validacion.csv`.
**Mapas:** `mapa_susceptibilidad.png`, `mapa_bajos_urbanos.png`.
**Rásters:** MDE, dirección de flujo (`d8.tif`), acumulación, HAND, altura sobre el río, TWI, profundidad de depresiones, índice y clases.

## Método (resumen)
1. **Terreno:** Copernicus GLO-30 reproyectado a POSGAR 2007 faja 2 (EPSG:5344), a 30 m, con mediana 3×3 para reducir el ruido de edificios y árboles. Las celdas de agua se excluyen con la máscara WBM de Copernicus.
2. **Hidrología (WhiteboxTools):** rotura de depresiones de menor costo, relleno, puntero D8, área de aporte, cauces (área de aporte ≥ 0,25 km²), HAND respecto de los cauces y altura sobre el río.
3. **Índice:** 35 % profundidad de depresión, 25 % HAND invertido, 25 % log del área de aporte y 15 % TWI. Se suaviza con media 3×3 y se clasifica por cuantiles de la zona urbana (50/75/90/97 %). La zona urbana es la unión de buffers de 100 m de las calles OSM, recortada al ejido (OSM 2684608).
4. **Escenarios de lluvia:** balance de volumen por bajo (lluvia × área de aporte × coeficiente 0,65 contra el volumen del bajo), sin red pluvial: es el peor caso. Las obras descuentan capacidad × duración de la tormenta.
5. **Río alto:** celdas y bajos cuya altura sobre el agua del río es menor que la subida simulada. La subida se mide respecto del nivel del río que registró el MDE. Para convertir lecturas de la regla de la AIC hace falta la cota del cero de la regla.
6. **Cuencas y recorridos:** se calculan en R a partir del puntero D8, aguas arriba (cuencas) y aguas abajo (recorridos).
7. **Validación:** acierto si un punto observado cae en clase 4–5 o a ≤ 60 m de un bajo, comparado con el mismo indicador en 1.000 puntos al azar de la zona urbana.

## Limitaciones
- Copernicus es un modelo de **superficie** con error vertical del orden de metros. Sirve para escurrimientos desde las bardas y bajos grandes, no para encharcamientos de una cuadra.
- No representa la red pluvial existente ni el tiempo: no da profundidades ni duraciones de anegamiento.
- El nivel del río es relativo al momento en que se tomó el MDE.
- Sin validación de campo, los resultados son hipótesis a verificar.

## Cómo validar
Después de cada tormenta, recorré puntos al azar en zonas de clase alta y baja, entre 1 y 12 horas después de la lluvia. Anotá si hay agua, una profundidad estimada, foto con GPS y hora. Cargalos en `observados.csv`, incluidos los puntos **sin** agua. Con 50 a 100 puntos de 2 o 3 tormentas ya se puede calcular la tasa de acierto y la curva ROC.

## Próximos pasos (nivel 2)
Modelo 2D de lluvia sobre la grilla (HEC-RAS 2D o Iber) en los sectores críticos, idealmente con drenaje dual (red pluvial en EPA SWMM) y el nivel del río como condición de borde.

## Cita
Ver `CITATION.cff`. Cada versión publicada en GitHub se archiva en Zenodo con DOI.

## Licencias y fuentes
- Código: MIT (`LICENSE`).
- Copernicus DEM GLO-30: © DLR e.V. 2010-2014 y © Airbus Defence and Space GmbH 2014-2018, provisto bajo COPERNICUS por la Unión Europea y la ESA.
- OpenStreetMap: © colaboradores de OpenStreetMap, ODbL. Las capas derivadas de OSM (calles, barrios, ejido, red COLE) deben redistribuirse bajo ODbL.
- AIC: Autoridad Interjurisdiccional de las Cuencas de los ríos Limay, Neuquén y Negro.
- Software: R, terra, sf, osmdata, WhiteboxTools (MIT).
