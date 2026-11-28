#Requires -Version 5.1
$ErrorActionPreference = "Stop"

$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
    Write-Host "==> Starting infra (docker compose)" -ForegroundColor Cyan
    docker compose up -d

    function Wait-Healthy($containerName, [int]$timeoutSec = 180) {
        Write-Host "    waiting for $containerName ..."
        $elapsed = 0
        while ($true) {
            $status = docker inspect --format '{{.State.Health.Status}}' $containerName 2>$null
            if ($status -eq "healthy") { return }
            if ($elapsed -ge $timeoutSec) { throw "$containerName did not become healthy within ${timeoutSec}s" }
            Start-Sleep -Seconds 3
            $elapsed += 3
        }
    }

    Write-Host "==> Waiting for containers to be healthy" -ForegroundColor Cyan
    Wait-Healthy "wd-kafka"
    Wait-Healthy "wd-postgres"
    Wait-Healthy "wd-pinot-controller"

    Write-Host "==> Creating Kafka topic 'orders'" -ForegroundColor Cyan
    docker exec wd-kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 `
        --create --if-not-exists --topic orders --partitions 1 --replication-factor 1

    Write-Host "==> Registering Pinot schemas" -ForegroundColor Cyan
    foreach ($schema in @("customers", "products", "orders")) {
        curl.exe -s -X POST -H "Content-Type: application/json" `
            -d "@pinot/schemas/$schema-schema.json" http://localhost:9000/schemas | Out-Null
    }

    Write-Host "==> Registering Pinot tables" -ForegroundColor Cyan
    foreach ($table in @("customers", "products", "orders")) {
        curl.exe -s -X POST -H "Content-Type: application/json" `
            -d "@pinot/tables/$table-table.json" http://localhost:9000/tables | Out-Null
    }

    Write-Host "==> Setting up Python simulator virtualenv" -ForegroundColor Cyan
    if (-not (Test-Path "simulator/.venv")) {
        python -m venv simulator/.venv
    }
    & simulator/.venv/Scripts/pip.exe install -q -r simulator/requirements.txt

    Write-Host "==> Exporting dimension snapshots from Postgres" -ForegroundColor Cyan
    & simulator/.venv/Scripts/python.exe simulator/export_dimensions.py

    Write-Host "==> Loading dimension tables into Pinot" -ForegroundColor Cyan
    docker exec wd-pinot-controller bin/pinot-admin.sh LaunchDataIngestionJob -jobSpecFile /pinot-data/jobspecs/customers-ingestion-job.yaml
    docker exec wd-pinot-controller bin/pinot-admin.sh LaunchDataIngestionJob -jobSpecFile /pinot-data/jobspecs/products-ingestion-job.yaml

    Write-Host ""
    Write-Host "==> Bootstrap complete." -ForegroundColor Green
    Write-Host "    Start the stream simulator:  simulator/.venv/Scripts/python.exe simulator/producer.py"
    Write-Host "    Pinot query console:         http://localhost:9000/#/query"
    Write-Host "    Frontend dashboard (once scaffolded): cd frontend; npm install; npm run dev"
}
finally {
    Pop-Location
}
