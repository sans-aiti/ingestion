# Metabase monitoring untuk ClickHouse

Metabase berjalan sebagai bagian dari Stack Portainer
`ingestion/docker-compose.server.yml`. PostgreSQL hanya menyimpan metadata
Metabase seperti user, question, dan dashboard. Ticks serta candles tetap dibaca
langsung dari ClickHouse.

## Secret server

Buat dua secret satu kali sebelum memperbarui Stack Portainer:

```bash
umask 077
openssl rand -base64 36 > /home/ubuntu/geonera/ingestion/metabase_db_password
openssl rand -base64 32 > /home/ubuntu/geonera/ingestion/metabase_encryption_key
chmod 600 /home/ubuntu/geonera/ingestion/metabase_db_password
chmod 600 /home/ubuntu/geonera/ingestion/metabase_encryption_key
```

Jangan mengganti atau menghapus `metabase_encryption_key` setelah datasource
dibuat karena key tersebut dipakai untuk mengenkripsi kredensial datasource di
database aplikasi Metabase.

## Akses

Metabase tidak membuka port host. Pada Cloudflare Tunnel tambahkan public
hostname, misalnya:

```text
metabase.sanjari.my.id -> http://geonera-metabase:3000
```

Cloudflared harus berada pada external Docker network `geonera` yang sama.

## Setup pertama

1. Buka hostname Metabase dan buat akun admin pertama.
2. Pilih **Add a database** lalu **ClickHouse**.
3. Isi koneksi internal berikut:

   - Host: `geonera-clickhouse`
   - Port: `8123`
   - Database: `geonera`
   - Username/password: kredensial ClickHouse yang tersedia
   - SSL: nonaktif, karena trafik hanya melewati network Docker internal

4. Matikan periodic refingerprinting dan opsi menjalankan ulang query secara
   otomatis untuk mengurangi scan tabel besar.
5. Buat collection `Geonera Monitoring`, lalu simpan setiap file pada folder
   `queries` sebagai Native SQL Question.
6. Untuk query yang memakai `{{instrument}}`, buat variable bertipe Text dengan
   default `XAUUSD`.

## Dashboard awal

| Query | Visualisasi yang disarankan |
|---|---|
| `01-overview.sql` | Detail/table atau beberapa number card |
| `02-monthly-coverage.sql` | Table dengan conditional formatting |
| `03-timeframe-integrity.sql` | Table; semua `*_ok=true`, `invalid=0` |
| `04-candles-per-month.sql` | Stacked bar/time series |
| `05-clickhouse-storage.sql` | Bar dan table |
| `06-running-queries.sql` | Table dengan refresh dashboard |
| `07-xauusd-monthly-seasonality.sql` | Bar rata-rata dan median return bulanan |
| `08-xauusd-seasonality-matrix.sql` | Heatmap return bulan per tahun |
| `09-xauusd-monthly-return-history.sql` | Line chart histori return bulanan |
| `10-xauusd-daily-cumulative-seasonality.sql` | Line chart seasonality kumulatif harian vs aktual 2026 |

Volume PostgreSQL bernama `geonera-metabase-postgres-data` dan tetap tersimpan
saat container diperbarui. Backup volume ini bersama kedua secret sebelum
upgrade Metabase.
