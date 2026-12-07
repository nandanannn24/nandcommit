# NandCommit

Sistem otomatisasi commit GitHub berbasis GitHub Actions yang ringan, gratis, mandiri, dan berjalan di cloud tanpa membutuhkan laptop atau server pribadi.

NandCommit dirancang dengan prinsip **transparansi**, **least privilege**, **maksimal 1 commit otomatis per hari (WIB / `Asia/Jakarta`)**, tanpa pemalsuan riwayat commit, serta menyediakan **Real Activity Mode** untuk pekerjaan pemeliharaan repository yang nyata.

## Arsitektur & Fitur Utama

| Komponen | Lokasi | Fungsi |
| :--- | :--- | :--- |
| Workflow GitHub Actions | [auto-commit.yml](.github/workflows/auto-commit.yml) | Trigger harian (`schedule` dengan `timezone: Asia/Jakarta`) + `workflow_dispatch`, concurrency control, least privilege (`contents: write`), timeout 10 menit. |
| Automation Engine | [auto-commit.sh](scripts/auto-commit.sh) | Loader konfigurasi, validasi ketat, kontrol jam eksekusi, pencegahan duplikat harian, dukungan mode `empty` & `real-activity`, safe push tanpa `--force`, dan GitHub Step Summary. |
| Real Activity Checker | [health-check.sh](scripts/health-check.sh) | Pemeriksaan kesehatan repository, validasi sintaks script & JSON, validasi dokumentasi & broken links, serta laporan statistik deterministik. |
| Konfigurasi Terpusat | [settings.json](config/settings.json) | Parameter mudah diubah (`AUTO_COMMIT_ENABLED`, `TIMEZONE`, `COMMIT_HOUR`, `COMMIT_AUTHOR_NAME`, `COMMIT_AUTHOR_EMAIL`, `DRY_RUN`, `COMMIT_MODE`). |

## Struktur Proyek

```text
nandcommit/
├── .github/
│   └── workflows/
│       └── auto-commit.yml
├── scripts/
│   ├── auto-commit.sh
│   └── health-check.sh
├── config/
│   └── settings.json
├── .gitattributes
├── .gitignore
└── README.md
```

## Konfigurasi

Seluruh parameter utama ada di [config/settings.json](config/settings.json) dan dapat di-override tanpa mengubah kode melalui **GitHub Repository Variables** (`Settings → Secrets and variables → Actions → Variables`).

| Kunci | Default | Deskripsi |
| :--- | :--- | :--- |
| `AUTO_COMMIT_ENABLED` | `true` | Mengaktifkan (`true`) atau menonaktifkan (`false`) otomatisasi. |
| `TIMEZONE` | `Asia/Jakarta` | Zona waktu IANA untuk evaluasi tanggal harian & jam eksekusi. |
| `COMMIT_HOUR` | `9` | Jam eksekusi minimal (`0`–`23`) dalam `TIMEZONE`. Jika Anda mengubah jam ini lebih awal dari jadwal cron (`17 9 * * *`), sesuaikan juga `on.schedule` di `.github/workflows/auto-commit.yml`. |
| `COMMIT_AUTHOR_NAME` | `Priyoga Listyo Ananda` | Nama identitas pemilik repository untuk commit. |
| `COMMIT_AUTHOR_EMAIL` | `replace-with-verified-or-noreply@users.noreply.github.com` | **Wajib diganti** dengan email GitHub terverifikasi atau GitHub noreply (`<id>+<username>@users.noreply.github.com`) sebelum menjalankan mode non-dry-run. |
| `DRY_RUN` | `false` | Jika `true`, seluruh validasi dan simulasi berjalan tanpa membuat commit maupun push. |
| `COMMIT_MODE` | `empty` | `empty` menggunakan `git commit --allow-empty` untuk pengujian; `real-activity` menjalankan pemeriksaan kesehatan repository dan hanya commit bila hasil pemeriksaan berubah. |
| `REAL_ACTIVITY.REPORT_PATH` | `reports/health-report.md` | Lokasi file laporan untuk mode `real-activity`. |
| `REAL_ACTIVITY.CHECK_EXTERNAL_LINKS` | `false` | Jika `true`, memeriksa ketersediaan tautan `http`/`https` publik di dokumentasi (host lokal/privat diblokir otomatis untuk mencegah SSRF). |
| `REAL_ACTIVITY.EXTERNAL_LINK_TIMEOUT_SECONDS` | `8` | Batas waktu pengecekan per tautan eksternal (`1`–`30` detik). |

### Urutan Prioritas Konfigurasi

1. Input manual `workflow_dispatch` (untuk `dry_run`, `mode`, `ignore_hour_window`)
2. GitHub Repository Variables (`vars.*`) / Environment variables lokal
3. Nilai default di `config/settings.json`

## Cara Setup & Deploy ke GitHub

1. **Siapkan repository khusus bernama `nandcommit`** di akun GitHub Anda (kosong, tanpa README/gitignore awal agar tidak konflik saat push pertama).
2. **Atur identitas email GitHub terverifikasi / noreply:**
   - Direkomendasikan melalui GitHub Repository Variable `COMMIT_AUTHOR_EMAIL` (agar email pribadi tidak hardcoded di repository publik), atau perbarui `COMMIT_AUTHOR_EMAIL` di [config/settings.json](config/settings.json).
3. **Pastikan izin `GITHUB_TOKEN` mendukung write pada workflow:**
   - Workflow sudah mendeklarasikan `permissions: contents: write` secara eksplisit.
   - Tidak perlu membuat Personal Access Token (PAT).
4. **Hubungkan remote dan push ke branch default (`main`):**
   ```bash
   cd nandcommit
   git remote add origin https://github.com/<username>/nandcommit.git
   git push -u origin main
   ```
   > **Catatan GitHub Actions:** Event `schedule` hanya berjalan pada **default branch** repository (umumnya `main`).
5. **Uji pertama kali melalui Manual Dispatch (Dry-Run):**
   - Buka tab **Actions → NandCommit Daily Automation → Run workflow**.
   - Biarkan `dry_run: true`, lalu klik **Run workflow**.
   - Periksa **Job Summary** untuk memastikan seluruh validasi dan zona waktu `Asia/Jakarta` berjalan normal.
6. **Aktifkan otomatisasi harian:**
   - Setelah dry-run sukses dan `COMMIT_AUTHOR_EMAIL` valid, jadwal harian (`09:17 Asia/Jakarta`) akan berjalan otomatis di cloud GitHub Actions tanpa laptop menyala.

## Mode Operasi

### 1. Empty Commit Mode (`COMMIT_MODE=empty`)
- Membuat commit kosong (`git commit --allow-empty`) maksimal 1 kali per hari kalender `Asia/Jakarta`.
- Pesan commit transparan:
  `chore(nandcommit): automated daily heartbeat (YYYY-MM-DD Asia/Jakarta) [skip ci]`
- Ditujukan untuk pengujian mekanisme otomatisasi ringan tanpa modifikasi file.

### 2. Real Activity Mode (`COMMIT_MODE=real-activity`)
- Menjalankan [scripts/health-check.sh](scripts/health-check.sh):
  - Pemeriksaan kelengkapan file inti & line ending Unix LF.
  - Validasi sintaks seluruh shell script (`bash -n`) & konfigurasi JSON.
  - Validasi struktur Markdown (heading H1, keseimbangan code fence) & pengecekan broken links.
  - Pembaruan statistik repository (jumlah file, distribusi tipe file, total baris, jumlah commit non-otomatis).
- Laporan di `reports/health-report.md` bersifat **deterministik** (tanpa timestamp volatil). Commit **hanya dibuat apabila terdapat perubahan nyata** pada hasil pemeriksaan.

## Pengujian Lokal (Dry-Run)

```bash
# Dry-run mode empty (aman, tanpa mengubah riwayat Git)
DRY_RUN=true IGNORE_HOUR_WINDOW=true bash scripts/auto-commit.sh

# Dry-run mode real-activity (aman, tanpa menulis ke working tree)
DRY_RUN=true COMMIT_MODE=real-activity IGNORE_HOUR_WINDOW=true bash scripts/auto-commit.sh
```

## Cara Mematikan / Menjeda Otomatisasi

Pilih salah satu:
1. **GitHub UI (tercepat):** Buka **Actions → NandCommit Daily Automation → menu `...` → Disable workflow**.
2. **Repository Variable:** Set `AUTO_COMMIT_ENABLED` = `false` pada `Settings → Secrets and variables → Actions → Variables` (job langsung di-skip di level GitHub Actions).
3. **File Config:** Ubah `"AUTO_COMMIT_ENABLED": false` di [config/settings.json](config/settings.json).

## Keamanan & Kepatuhan GitHub Acceptable Use Policies

- **Least Privilege:** Workflow menerapkan top-level `permissions: {}` dan hanya membuka `contents: write` pada job `nandcommit`. Action `actions/checkout` di-pin ke full commit SHA (`v6.1.0`, Node 24).
- **Tanpa PAT & Tanpa Credential Bocor:** Menggunakan `GITHUB_TOKEN` sementara bawaan GitHub Actions. Token dan URL remote berkredensial tidak pernah dicetak ke log.
- **Anti-Infinite Loop (4 Lapis):**
  1. Workflow hanya dipicu oleh `schedule` dan `workflow_dispatch` (bukan `push`).
  2. Push menggunakan `GITHUB_TOKEN` tidak memicu workflow baru secara rekursif (aturan resmi GitHub Actions).
  3. Pesan commit menyertakan penanda `[skip ci]`.
  4. Duplicate prevention menolak eksekusi kedua di tanggal `Asia/Jakarta` yang sama.
- **Tanpa Modifikasi Git Global:** Identitas commit diteruskan lewat flag per-perintah (`git -c user.name=... -c user.email=...`) tanpa menyentuh `~/.gitconfig` maupun `.git/config`.
- **Tanpa Force Push & Tanpa Backdating:** Push menggunakan fast-forward standar (`git push origin HEAD:refs/heads/<branch>`), dan `GIT_AUTHOR_DATE`/`GIT_COMMITTER_DATE` di-unset secara eksplisit.
- **Kepatuhan GitHub AUP:**
  - Maksimal 1 commit otomatis per hari, pesan commit jujur dan transparan, tanpa akun bot palsu, tanpa bulk/spam commit, dan terisolasi di repository `nandcommit`.
  - Sesuai kebijakan resmi GitHub Actions, workflow terjadwal pada **repository publik** dapat dinonaktifkan otomatis jika tidak ada aktivitas repository selama **60 hari** (dapat diaktifkan kembali lewat tab Actions).
  - Untuk pemakaian jangka panjang yang memberikan nilai tambah nyata, disarankan beralih ke `COMMIT_MODE: "real-activity"`.
