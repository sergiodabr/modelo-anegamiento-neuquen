# Cambios

## 0.1.4 (2026-12-16)
- Filtra puntos de OSM que no son equipamientos (por ejemplo, entradas de estacionamiento de hospitales).
- Los reintentos de barrios, escuelas y salud usan los cuatro servidores de Overpass (antes, con caché, solo probaban uno).

## 0.1.3 (2026-12-15)
- Ranking de calles: mide los metros de cada calle dentro de zonas de susceptibilidad alta o muy alta (antes sumaba el tramo entero y favorecía rutas largas); excluye "Sin Nombre"; marca rutas, tierra y cercanía a bajos.
- Reintenta la descarga de centros de salud si el caché quedó sin ellos (igual que con escuelas).

## 0.1.2 (2026-12-15)
- Copernicus se descarga al disco (salida_anegamiento/copernicus), se verifica cada hoja y se reintenta si la descarga se corta. Lo ya bajado se reutiliza.
- Aviso claro si WhiteboxTools no genera un archivo.

## 0.1.1 (2026-12-14)
- Calles y equipamientos expuestos se limitan a la zona urbana / ejido (antes entraban rutas fuera de la ciudad).
- Reintento de barrios y escuelas si la descarga de OpenStreetMap falló, con aviso en consola.

## 0.1.0 (2026-12-14)
- Nivel 1: depresiones, acumulación, cauces, HAND, TWI e índice de susceptibilidad sobre Copernicus GLO-30.
- Suavizado del MDE, máscara de agua Copernicus y zona urbana recortada al ejido (OSM 2684608).
- Escenarios de lluvia por balance de volumen, tormentas reales de la AIC, río alto y obras de desagüe.
- Cauces vectoriales, cuencas de aporte de cada bajo, recorrido del agua desde puntos y resumen por barrio.
- Cruce con calles, escuelas, salud y red COLE; validación contra puntos observados.
