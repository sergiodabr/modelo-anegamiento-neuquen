# Fija las versiones exactas de los paquetes para que el modelo sea reproducible.
# Correr UNA vez, después de que modelo_anegamiento_neuquen.R haya funcionado en tu PC.
# Genera renv.lock: subilo al repositorio junto con el script.
if (!requireNamespace("renv", quietly = TRUE)) install.packages("renv")
renv::init(bare = TRUE, restart = FALSE)
renv::install(c("terra", "sf", "whitebox", "osmdata", "tidygeocoder"))
renv::snapshot(prompt = FALSE)
message("Listo: renv.lock creado. Quien clone el repositorio ejecuta renv::restore() y obtiene las mismas versiones.")
