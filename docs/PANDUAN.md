# Panduan Pemakaian MARS

Panduan ini buat kita yang ngurus banyak repo sekaligus, baik yang ditaruh rata di satu folder maupun yang dikelompokkan per domain (`<root>/<domain>/<repo>`). Bagian 1 buat setup pertama kali, sisanya bisa dipakai sebagai referensi harian.

Contoh di sini pakai nama generik (`payment-service`, `domainA`, `example.com`). Ganti dengan nama di workspace kamu sendiri.

## Daftar isi

1. [Instalasi dan setup awal](#1-instalasi-dan-setup-awal)
2. [Rutinitas harian](#2-rutinitas-harian)
3. [Knowledge graph](#3-knowledge-graph)
4. [Integrasi Antigravity](#4-integrasi-antigravity)
5. [Troubleshooting dan FAQ](#5-troubleshooting-dan-faq)
6. [Referensi singkat](#6-referensi-singkat)

## 1. Instalasi dan setup awal

### Yang perlu ada

`git`, `jq`, dan `sqlite3` wajib. `codegraph` opsional, cuma kepakai kalau mau index simbol per repo.

### Pasang perintah `mars`

```bash
git clone https://github.com/ap-abdi-setiawan/microservices-manager.git ~/tools/microservices-manager
chmod +x ~/tools/microservices-manager/manager.sh
ln -s ~/tools/microservices-manager/manager.sh /usr/local/bin/mars
mars -v
```

Semua config MARS disimpan di `~/.mars/`. Repo yang kamu kelola nggak disentuh sama sekali waktu setup.

### Daftarkan workspace

Masuk ke folder root workspace, lalu jalankan `init`:

```bash
cd ~/workspace
mars init -y --name myproject --branch auto --convention ~/conventions/myproject
```

- `--branch auto` artinya tiap repo pakai default branch-nya sendiri (`origin/HEAD`, lalu `main`, lalu `master`).
- `--convention` boleh path relatif dari root atau path absolut. Isi `none` kalau belum punya folder konvensi.

MARS nyari repo sampai 3 level ke dalam. Jadi `domainA/payment-service` kebaca dengan domain `domainA`, dan repo yang langsung di root domain-nya kosong. Untuk tiap repo, MARS juga nyimpen stack-nya (`maven`, `gradle`, `angular`, `android`, `ios`, `flutter`, `node`, atau `other`).

Ada dua hal yang perlu diperhatiin:

- Git worktree nggak didaftarkan. MARS bakal nampilin baris `[SKIP]` buat tiap worktree yang ketemu.
- Kalau ada dua repo dengan nama folder yang sama di domain berbeda, `init` berhenti dan nyebutin dua path-nya. Rename salah satu dulu, baru ulang.

Cek hasilnya:

```bash
mars list            # repo per domain, status git, dan branch sync
mars config show     # config project, termasuk key tambahan
```

### Setting tambahan per project

Setting ini opsional, disimpan sebagai JSON lewat `mars config set <key> <json>`. Kirim `null` buat hapus key. Setting ini tetap aman walaupun nanti `init` atau `config rescan` dijalankan ulang.

| Key | Fungsinya |
|-----|-----------|
| `ignore` | Pola nama repo yang dilewati graph, misalnya repo backup atau contoh |
| `stack_conventions` | Folder konvensi yang ditunjukkan ke agent untuk tiap stack |
| `url_rules` | Aturan buat nyocokin URL di kode ke repo tujuan |
| `sync` | `jobs` (default 8), `report_dir`, dan `insight_cmd` |
| `domain_source` | File TSV `<domain><TAB><repo>` buat dicocokkan dengan susunan folder |

Contoh:

```bash
mars config set ignore '["*-backup","*-example","*-test"]'

mars config set stack_conventions '{"maven":["java","spring-boot"],"gradle":["java","spring-boot"],"angular":["typescript","angular"],"android":["kotlin","android"],"ios":["swift","ios"]}'

mars config set sync '{"jobs":8,"report_dir":".pull-reports","insight_cmd":""}'

mars config set domain_source '"team-mapping.tsv"'
```

`url_rules` dibahas di [bagian 3](#url_rules-nyocokin-url-ke-repo).

Kalau mau output CLI dalam bahasa Indonesia, jalankan `mars config lang id`.

## 2. Rutinitas harian

### Tarik update semua repo

```bash
mars sync                    # semua repo
mars sync --domain domainA   # satu domain
mars sync -r payment-service # satu repo
```

Sync ini cuma fast-forward dan jalan paralel. Repo dilewati tanpa diubah kalau:

- ada perubahan yang belum di-commit (masih di-fetch, tapi nggak di-merge),
- lagi detached HEAD,
- branch-nya nggak punya upstream,
- nggak bisa fast-forward karena udah diverged.

Di akhir, MARS nampilin ringkasan jumlah repo yang updated, up-to-date, skipped, dan error, plus daftar repo yang di-skip beserta alasannya.

Kalau `-b <branch>` dipakai, repo cuma diproses kalau memang lagi di branch itu. Selain itu dilewati dengan keterangan branch yang sedang aktif.

### Laporan dan insight

Kalau `sync.report_dir` diisi, tiap sync nulis laporan Markdown ke `<root>/<report_dir>/<tanggal>-<jam>.md`. Isinya branch remote baru dan commit baru di default branch, lengkap dengan link compare, area file yang berubah, dan daftar commit.

Kalau `sync.insight_cmd` diisi dan ada yang baru, laporan itu dikirim ke perintah tersebut lewat stdin, dan hasilnya ditambahkan di bagian bawah laporan. Contohnya pakai Claude CLI:

```bash
mars config set sync '{"jobs":8,"report_dir":".pull-reports","insight_cmd":"claude -p '\''Rangkum report git pull ini per repo, sebut siapa yang ngerjain dan Jira ID kalau ada.'\''"}'
```

Buat bikin ulang insight dari laporan terakhir, atau dari file tertentu:

```bash
mars sync insight
mars sync insight .pull-reports/2026-01-31-0900.md
```

### Lihat status repo

```bash
mars list
mars list --domain domainA
mars -l -i myproject      # dari folder mana saja
```

### Pindah branch

`switch` wajib dikasih cakupan, supaya nggak ada yang nggak sengaja mindahin 100 repo sekaligus:

```bash
mars switch -r payment-service -b develop
mars switch --domain domainA -b develop
mars switch --all -b main
```

Repo yang punya perubahan belum di-commit dilewati. Kalau branch-nya belum ada di lokal tapi ada di `origin`, MARS bikin tracking branch. Kalau di `origin` juga nggak ada, repo itu ditandai `missing`, dan MARS nggak pernah bikin branch baru dari nol.

Tanpa `-b`, target-nya adalah branch sync yang sudah dikonfigurasi untuk repo itu.

### Atur branch per project atau per repo

```bash
mars config branch auto                     # tiap repo pakai default-nya sendiri
mars config branch master                   # semua repo pakai master
mars config repo-branch payment-service dev # override satu repo
mars config repo-branch payment-service auto
```

## 3. Knowledge graph

Graph ini nyimpen hubungan antar repo di SQLite lokal (`~/.mars/graphs/<project>.db`). Isinya hasil scan kode: panggilan HTTP, route gateway (Spring Cloud Gateway), gRPC, event/topic, dan dependency package (Maven, Gradle, npm, dll).

### Bangun dan perbarui

```bash
mars graph init                     # scan semua repo, pertama kali
mars graph sync                     # scan ulang semua repo
mars graph sync --domain domainA    # cuma satu domain, edge repo lain tetap disimpan
mars graph sync -r payment-service  # cuma satu repo
```

Di workspace yang besar, scan penuh bisa makan beberapa menit. Buat harian, cukup `--domain` atau `-r` untuk area yang lagi kamu kerjain.

CodeGraph (index simbol di dalam satu repo) cuma jalan kalau diminta, dan harus pakai cakupan:

```bash
mars graph sync -r payment-service --codegraph
```

### Pakai graph-nya

```bash
mars graph status                         # statistik dan host yang belum ke-resolve
mars graph deps payment-service           # siapa yang manggil, dan dia manggil siapa
mars graph impact payment-service --depth 3   # efek berantai kalau service ini berubah
mars graph query /api/v1/payments         # cari route, topic, package, atau edge
mars graph export --format mermaid -o graph.md
```

Sebelum ngubah kontrak API, jalankan `graph impact` dulu. Service dengan banyak pemanggil butuh koordinasi lebih.

Kalau ada hubungan yang nggak ketangkep scanner, misalnya webhook yang URL-nya dirakit saat runtime, tambahkan manual. Link manual nggak ilang waktu scan ulang:

```bash
mars graph link billing-service notification-service -t manual -d "webhook payment.settled"
mars graph unlink billing-service notification-service -d "webhook payment.settled"
```

### `url_rules`: nyocokin URL ke repo

Tanpa `url_rules`, MARS cuma nebak dari nama repo yang muncul di URL. Kalau URL service di tempatmu punya pola tertentu, misalnya `payment-sit-api.example.com` atau lewat gateway, set aturannya:

```bash
mars config set url_rules '{
  "internal_domain": "example.com",
  "host_aliases": { "internal*.example.com": "internal-gateway" },
  "host_patterns": [
    { "match": "^(?<x>[a-z0-9-]+?)-(?:(?:dev|sit|uat)-)?api\\.example\\.com$", "repo": "{x}-service" }
  ]
}'
```

Urutan pencocokannya:

1. `host_aliases`: pola glob host ke nama repo, cocok buat gateway.
2. Segmen pertama path yang sama persis dengan nama repo, misalnya `/payment-service/...`.
3. `host_patterns`: regex dengan named capture. `{x}` diganti hasil capture, dan cuma dipakai kalau repo hasilnya memang ada.

Host di luar `internal_domain` diabaikan. Host internal yang nggak cocok aturan mana pun disimpan sebagai `external:<host>` dan muncul di bagian "Unresolved hosts" di `graph status`. Dari daftar itu kita bisa nentuin, host mana yang perlu ditambah ke `host_aliases`, dan mana yang memang bukan service (CDN, halaman web, pihak ketiga).

Habis ngubah `url_rules`, jalankan `mars graph sync` biar edge-nya dihitung ulang.

### Batasan yang perlu diingat

Graph ini hasil scan statis. File test nggak dihitung. URL yang dirakit dinamis, panggilan lewat config server, atau hal-hal yang cuma kelihatan saat runtime bisa kelewat. Route yang dipakai lebih dari satu service juga sengaja dilewati, karena tujuannya nggak bisa dipastikan. Jadi anggap graph ini peta awal, bukan kebenaran mutlak.

## 4. Integrasi Antigravity

### Pasang plugin

```bash
mars agent install        # default-nya Antigravity
mars agent status
```

Plugin dipasang di `~/.gemini/config/plugins/mars/`. Isinya hook SessionStart, rule, skill, dan MCP server. Nggak ada file yang ditulis ke repo service.

Agent lain bisa dipasang kalau perlu: `--claude`, `--cursor`, `--gemini`, `--codex`, atau `--all`.

### Apa yang dilihat agent

Tiap kali sesi Antigravity dibuka, hook nyuntikin blok `[MARS_CONTEXT]`. Isinya menyesuaikan folder yang dibuka:

| Dibuka di | Isi konteks |
|-----------|-------------|
| Root workspace | Nama project, daftar domain dan jumlah repo |
| Folder domain | Domain aktif, repo di domain itu, ringkasan graph domain |
| Folder repo | Repo aktif, domain dan stack-nya, folder konvensi untuk stack itu, pemanggil dan dependency dari graph |

Panjangnya dibatasi 60 baris (bisa diubah lewat env `MARS_CONTEXT_MAX_LINES`). Kalau workspace Antigravity punya beberapa folder, semua folder dibaca.

Buat ngecek apa yang bakal dilihat agent, tanpa buka Antigravity:

```bash
cd ~/workspace/domainA/payment-service
mars agent context
```

### Tool MCP

Agent bisa langsung manggil graph lewat MCP, tanpa terminal: `mars_graph_deps`, `mars_graph_impact`, `mars_graph_query`, `mars_graph_link`, dan `mars_agent_context`. Tool ini cuma jalan kalau workspace yang dibuka memang bagian dari project MARS yang sama. Workspace di root dan folder domain juga diizinkan.

### Skill bawaan

- `/solutioning`: ngajak ngobrol soal rencana perubahan, ngecek graph dan konvensi, lalu bikin dokumen solutioning di `<root>/.mars/solutioning/`.
- `/make-cards`: mecah dokumen solutioning jadi kartu Jira. Butuh dokumen solutioning yang sudah ada.

## 5. Troubleshooting dan FAQ

**Repo selalu di-skip waktu sync.**
Lihat alasannya di ringkasan. Kalau "dirty", commit atau stash dulu. Kalau "tanpa upstream", jalankan `git branch -u origin/<branch>` di repo itu. Kalau "tidak bisa fast-forward", berarti branch lokal dan remote sudah beda arah, jadi selesaikan manual dengan rebase atau merge.

**Repo baru nggak muncul di `mars list`.**
Jalankan `mars config rescan`. Setting dari `config set` dan override branch tetap aman.

**`init` berhenti karena nama repo dobel.**
MARS pakai nama folder repo sebagai identitas, jadi nama harus unik di seluruh workspace. Rename salah satu foldernya.

**Ada peringatan soal mapping domain.**
Isi file `domain_source` beda dengan susunan folder. Rapikan salah satunya. Ini cuma peringatan, nggak ngeblok apa pun.

**`graph sync` lama.**
Pakai `--domain` atau `-r`. Cek juga `ignore`, karena repo backup, contoh, dan test nggak perlu di-scan.

**Graph nunjukin hubungan yang aneh.**
Cek detail-nya pakai `mars graph deps <service>`. Kalau memang salah, hapus pakai `mars graph unlink`. Kalau asalnya dari URL, perbaiki `url_rules`.

**Banyak host di "Unresolved hosts".**
Host yang sebenarnya gateway atau service ditambahkan ke `host_aliases`. Sisanya, yang memang halaman web atau CDN, biarkan saja.

**`[MARS_CONTEXT]` nggak muncul di Antigravity.**
Cek `mars agent status`, lalu `mars agent context --dir <folder>`. Kalau perintah kedua kosong, folder itu belum terdaftar di project mana pun. Kalau isinya ada, coba buka ulang sesi Antigravity.

**`switch` nolak jalan.**
Tambahkan cakupan: `-r`, `--domain`, atau `--all`.

## 6. Referensi singkat

| Perintah | Fungsi |
|----------|--------|
| `mars init [-y] [--name n] [--branch m] [--convention d]` | Daftarkan workspace di folder ini |
| `mars inventory` | Daftar semua project |
| `mars list [-r repo] [--domain d] [-i p]` | Status git per repo |
| `mars sync [-r repo] [--domain d] [-b branch]` | Fast-forward repo |
| `mars sync insight [report]` | Jalankan ulang insight |
| `mars switch (-r repo \| --domain d \| --all) [-b branch]` | Pindah branch |
| `mars open <project> [-r repo]` | Buka folder project atau repo di Finder |
| `mars delete <project>` | Hapus project dari config (file aman) |
| `mars config show` | Lihat config |
| `mars config set <key> <json\|null>` | Simpan setting tambahan |
| `mars config branch <auto\|main\|master\|nama>` | Strategi branch project |
| `mars config repo-branch <repo> <branch\|auto>` | Override branch satu repo |
| `mars config convention <dir\|none>` | Ganti folder konvensi |
| `mars config rescan` | Scan ulang repo |
| `mars config lang <en\|id>` | Bahasa CLI |
| `mars graph init\|sync [--domain d\|-r repo] [--codegraph]` | Bangun atau perbarui graph |
| `mars graph status` | Statistik dan host yang belum ke-resolve |
| `mars graph deps\|impact <service>` | Hubungan dan efek berantai |
| `mars graph query <kata>` | Cari di graph |
| `mars graph link\|unlink <src> <dst>` | Edge manual |
| `mars graph export --format mermaid\|json\|dot` | Ekspor graph |
| `mars agent install\|uninstall\|status` | Kelola plugin agent |
| `mars agent context [--dir path]` | Lihat konteks yang dikirim ke agent |

Perintah `list`, `sync`, `switch`, `config`, dan `graph` bisa dijalankan dari folder mana saja dengan menambahkan `-i <project>`. Detail flag lengkap ada di `mars -h`.
