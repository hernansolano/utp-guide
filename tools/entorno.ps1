# Cambia el entorno activo (grafo + balizas) copiando uno de assets/data/entornos/.
# Uso:  ./tools/entorno.ps1 demo   (piso de demostración, ficticio)
param([string]$nombre)

$ent = "assets/data/entornos"
if (-not $nombre -or -not (Test-Path "$ent/$nombre")) {
    Write-Host "Entornos disponibles:"
    Get-ChildItem $ent -Directory | ForEach-Object { Write-Host "  - $($_.Name)" }
    exit 1
}
Copy-Item "$ent/$nombre/grafo.json" "assets/data/grafo.json" -Force
Copy-Item "$ent/$nombre/beacon_config.json" "assets/data/beacon_config.json" -Force
Write-Host "Entorno activo: $nombre"
Write-Host "Reinicia la app (detener y 'flutter run') para que cargue el nuevo mapa."
