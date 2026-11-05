# Geonera ClickHouse ingestion infrastructure

Folder ini menyimpan konfigurasi ClickHouse di server dan tunnel Cloudflare di mesin pengembang.

## Komponen

- `docker-compose.server.yml`: definisi Stack Portainer `geonera-clickhouse`, terhubung ke external Docker network `geonera` bersama `cloudflared-tunnel`.
- `docker-compose.local-tunnel.yml`: membuka native ClickHouse remote pada `127.0.0.1:9000` melalui Cloudflare Access.
- `/home/ubuntu/geonera/ingestion/clickhouse_password`: secret password di server yang di-mount read-only ke container.
- `metabase/`: petunjuk setup Metabase serta kumpulan query monitoring ticks,
  candles, integritas timeframe, storage, dan running query.

ClickHouse tidak mempublikasikan port 8123 atau 9000 langsung pada host server. Akses remote masuk melalui Cloudflare Tunnel.

Stack menggunakan external named volumes `geonera-clickhouse-data` dan `geonera-clickhouse-logs`. Menghapus atau memperbarui Stack tidak otomatis menghapus data tersebut.

Stack server juga menjalankan `geonera-metabase` dan PostgreSQL metadata
`geonera-metabase-postgres`. Metabase tidak mengekspos port host dan dapat
dipublikasikan melalui Cloudflare Tunnel ke `http://geonera-metabase:3000`.
Instruksi lengkap berada di `metabase/README.md`.

## Menjalankan tunnel lokal

```powershell
docker compose -f .\docker-compose.local-tunnel.yml pull
docker compose -f .\docker-compose.local-tunnel.yml up -d
```

Sesudah tunnel tersambung, aplikasi yang memakai native ClickHouse protocol menggunakan:

```text
host: 127.0.0.1
port: 9000
```

Hostname `clickhouse.sanjari.my.id` adalah endpoint HTTP ClickHouse dan dapat diakses langsung melalui HTTPS. Hostname `clickhouse-tunnel.sanjari.my.id` adalah endpoint TCP untuk native protocol yang dipakai service Go.

Contoh health check HTTP:

```powershell
$pair = "${env:CLICKHOUSE_USER}:${env:CLICKHOUSE_PASSWORD}"
$token = [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes($pair))
Invoke-WebRequest `
  -Uri "https://clickhouse.sanjari.my.id/?query=SELECT%201" `
  -Headers @{ Authorization = "Basic $token" }
```

## Schema ingestion

Schema tick dan candle berada di:

- `..\ticks\script-clickhouse-ticks.sql`
- `..\candles\script-clickhouse-candles.sql`

Jalankan schema tick terlebih dahulu, kemudian schema candle.

## Ingestion tick bulanan dari workstation lokal

Downloader dan importer mendukung satu instrumen melalui `INSTRUMENT` serta shared folder melalui `BI5_ROOT`.

Contoh XAUUSD untuk Mei 2003:

```powershell
$env:INSTRUMENT = "XAUUSD"
$env:START_DATE = "2003-05-01"
$env:END_DATE = "2003-05-31"
$env:BI5_ROOT = "C:\dev\geonera\repo\ingestion\data\bi5"

Set-Location C:\dev\geonera\repo\dukascopy
go run .
```

Jalankan tunnel native dan importer tick:

```powershell
Set-Location C:\dev\geonera\repo
docker compose -f .\ingestion\docker-compose.local-tunnel.yml up -d

$env:CLICKHOUSE_HOST = "127.0.0.1"
$env:CLICKHOUSE_PORT = "9000"
$env:CLICKHOUSE_DB = "geonera"
$env:CLICKHOUSE_USER = "geonera_admin"
$env:CLICKHOUSE_PASSWORD = "<password-yang-sudah-ada>"

Set-Location C:\dev\geonera\repo\ticks
go run .
```

Importer memeriksa `ticks_status` per instrumen dan jam. Menjalankan ulang bulan yang sama akan melewati jam yang sudah berstatus `completed`.

## Worker server ARM64 melalui Portainer

Image `sansalfian/geonera-ingestion-worker:1.0.0-arm64` berisi downloader Dukascopy, importer tick, validasi bulanan, retry, pembersihan BI5, dan report TSV. Image ditujukan untuk server Linux ARM64 dan tidak mengekspos port.

Stack Portainer untuk XAUUSD Januari-Desember 2011 berada di `docker-compose.worker.server.yml`. Stack menggunakan network external `geonera`, membaca password ClickHouse yang sudah ada secara read-only, dan menyimpan data kerja/report pada `/home/ubuntu/geonera/ingestion-worker/data`.
Container dijalankan sebagai UID/GID `1001:1001`, sesuai akun `ubuntu` pada server, sehingga secret mode `600` tetap dapat dipertahankan.

Build lokal untuk server ARM64:

```powershell
docker buildx build `
  --builder oracle-remote `
  --platform linux/arm64 `
  --file .\ingestion\worker\Dockerfile `
  --tag sansalfian/geonera-ingestion-worker:1.0.0-arm64 `
  --tag sansalfian/geonera-ingestion-worker:latest-arm64 `
  --push `
  .
```

Report akhir tersedia di `/home/ubuntu/geonera/ingestion-worker/data/reports/xauusd-2011-01-to-2011-12.tsv` setelah container berakhir dengan status sukses.

Stack lanjutan 2012 berada di `docker-compose.worker.2012.server.yml`. Stack ini hanya boleh dijalankan setelah validasi penuh 2011 berhasil dan menggunakan container terpisah `geonera-ingestion-xauusd-2012` dengan report `xauusd-2012-01-to-2012-12.tsv`.
