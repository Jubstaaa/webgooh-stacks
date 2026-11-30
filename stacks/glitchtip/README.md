# GlitchTip (errors.webgooh.tech)

Droplet'teki (webgooh, 2 GB RAM, 1 vCPU) uygulamalar icin kendi barindirdigin hata takibi. Sadece bu droplet'teki projeler kullanir; Bishy kapsam disidir. Uptime izleme Upbeat'te kalir, GlitchTip'te kapali.

Dosyalar `/opt/glitchtip` altina gider:

| Dosya | Ne |
| --- | --- |
| `docker-compose.yml` | Postgres 18 + GlitchTip 6 (all-in-one), Valkey yok |
| `.env.example` | Infisical'e girecek anahtarlar (`/opt/glitchtip/.env` buradan render edilir) |
| `backup.sh` | `pg_dump` yedegi, Cronicle isi bunu calistirir |

## Kaynak ihtiyaci

Resmi dokumana gore (https://glitchtip.com/documentation/install): onerilen 512 MB RAM, x86 veya arm64 CPU; all-in-one kurulumda en az 256 MB; depolama yaklasik 30 GB / ayda 1 milyon olay. `VALKEY_URL=''` gorev kuyrugu, cache ve oturumlari Postgres'e tasir, ayri Valkey kapsayicisi gerekmez; dokumanin ornek compose dosyasi (https://glitchtip.com/assets/compose.sample.yml) 256-512 MB hedefi icin Valkey, log alimi ve uptime'i kapatmayi onerir. Postgres icin `max_locks_per_transaction = 512` onerilir.

Bu pakette tavan: GlitchTip 384 MB, Postgres 256 MB (toplam 640 MB tavan, tipik kullanim bunun altinda). Droplet'te bos RAM az (proxy Caddyfile'indaki not: yaklasik 160 MB bos). Kurmadan once `free -m` bak. Bos RAM + swap bu tavani karsilamiyorsa droplet'i 4 GB'a buyutmek gerekir; karar senin. `VTASKS_CONCURRENCY=8` ve Postgres ayarlari (`shared_buffers=64MB`, `max_connections=40`) bu kutu icin secilmis baslangic degerleridir, resmi dokumanin onerisi degildir; Beszel'de bellek kullanimina bakip ayarla.

## Host uzerinde bir kerelik adimlar

Root olarak. Proxy PR'indaki (webgooh-proxy #13) baseline satiri `200` bekler: Access basligi olmayan `GET /` istegi Caddy'de backend'in `/_health/` adresine cevrilir (yalnizca web sureci cevap veriyor mu, veritabanina bakmaz); backend kapaliyken 502 doner. Stack ayakta degilken PR merge edilirse smoke basarisiz olur ve deploy geri alinir, bu yuzden PR'i stack ayaktayken merge et.

1. On kontrol:

   ```bash
   free -m
   df -h /
   ss -ltnp | grep ':3020' || echo 'port 3020 bos'
   ```

   3020 doluysa compose'taki `127.0.0.1:3020:8000` ve proxy PR'indaki `reverse_proxy 127.0.0.1:3020` birlikte baska bir porta cekilmeli.

2. Infisical: `glitchtip` adinda proje (acw'nin projesi gibi), environment `prod`. `.env.example` icindeki anahtarlari doldur:

   ```bash
   openssl rand -hex 32     # SECRET_KEY
   openssl rand -hex 24     # POSTGRES_PASSWORD
   ```

   `DATABASE_URL` icindeki parola `POSTGRES_PASSWORD` ile ayni olmali (`postgres://glitchtip:<parola>@postgres:5432/glitchtip`; parola hex oldugu icin URL'de kacis gerekmez). `SECRET_KEY` baska hicbir yerde kullanilmayan, sadece Infisical'de duran en az 64 hex karakterlik bir deger olmali.

3. infisical-agent: acw icin kullandigin template girdisinin kopyasini `glitchtip` projesi ve `/opt/glitchtip/.env` hedefiyle ekle (hedef dosya root, 0600), degisince `docker compose -f /opt/glitchtip/docker-compose.yml up -d` calistiracak sekilde (acw girdisindeki komutun aynisi, yolu degisik). Agent'i yeniden yukle, `/opt/glitchtip/.env` olustugunu kontrol et.

4. Dizinler ve dosyalar:

   ```bash
   mkdir -p /opt/glitchtip/backups
   chown 999:999 /opt/glitchtip/backups && chmod 700 /opt/glitchtip/backups
   # docker-compose.yml ve backup.sh dosyalarini /opt/glitchtip altina kopyala
   chmod +x /opt/glitchtip/backup.sh
   ```

   `backups` dizini Postgres kapsayicisinin kullanicisina (uid 999) aittir, cunku `pg_dump` dosyayi kapsayicidan yazar. Veri dizini bilerek `/opt` disinda, Docker'in adlandirilmis volume'unda (`pg-data`): gece "droplet backup" `/opt` altini tar'liyor ve calisan bir Postgres'in veri dizini tutarsiz kopyalanir; tutarli kopya `backups/` icindeki dump'tir.

5. Ayaga kaldir:

   ```bash
   cd /opt/glitchtip
   docker compose pull
   docker compose up -d --wait
   curl -fsS http://127.0.0.1:3020/_health/ && echo
   curl -s -o /dev/null -w '%{http_code}\n' --resolve errors.webgooh.tech:443:127.0.0.1 -k https://errors.webgooh.tech/
   ```

   Ilk migrasyonlar kendiliginden calisir. Ikinci komut proxy PR'i merge edilmeden 000 doner; merge sonrasi `200` beklenir (health). Basliksiz diger yollar (`/api/0/projects/`) 403 doner; `-H 'Cf-Access-Jwt-Assertion: x'` ile `/` arayuzu verir.

6. Ilk kullanici: kayit sadece ilk kullanici icin acik, sonra kapanir (`ENABLE_USER_REGISTRATION=False` compose'ta ayarli; dokuman: "when False, user self-signup is disabled after the first user is registered", https://glitchtip.com/documentation/install#configuration; `ENABLE_ORGANIZATION_CREATION=False` de ayarli). Cloudflare Access hazir olunca `https://errors.webgooh.tech` adresinden kayit ol, organizasyon ve proje olustur. Ilk kullaniciyi olusturduktan sonra baska birinin kayit olamadigini kontrol et. Istersen terminalden:

   ```bash
   docker compose exec web ./manage.py createsuperuser
   ```

7. Her proje icin DSN'i proje ayarlarindan al ve uygulamanin Infisical'ine koy. Bu paket hicbir uygulamaya SDK eklemez.

8. Posta: droplet'te giden SMTP kapali (acw bunu Cloudflare Worker ile asiyor), bu yuzden `EMAIL_URL=consolemail://` ile baslar; davet baglantilarini arayuzde gorursun. E-posta uyarisi yerine proje ayarlarindan webhook alicisi (Slack/Discord/genel) tanimla.

## Cloudflare (yazma API'si cagirilmadi)

Access uygulamalari ('Webgooh Errors' arayuz icin, 'Webgooh Errors ingestion' bypass icin) olusturuldu. Kalan ve kontrol edilecekler:

1. DNS: `errors` kaydi, `cron` ile ayni droplet adresine, proxied (turuncu bulut).
2. Bypass uygulamasi sadece su yollari kapsamali: `/api/*/envelope/`, `/api/*/store/`, `/api/*/security/` (GlitchTip'in kabul yollari: `envelope` ve `store` Sentry uyumlu SDK'lar, `security` tarayicinin CSP raporlari icin; kaynak: glitchtip-backend `glitchtip/urls.py`, `apps/event_ingest/api.py`). `minidump` ve `/v1/logs` (OTLP) kullanilmiyor, acma. Caddy de ayni listeyi tam eslesmeyle kabul eder (sadece POST/OPTIONS, 1 MB govde siniri); baska her yol Access'in `Cf-Access-Jwt-Assertion` basligini ister, yoksa 403.
3. SSL/TLS: `cron` ve `metrics` nasilsa oyle (Caddy `tls internal`, ayni mod).
4. Rate limiting: Caddy'nin standart imajinda rate-limit modulu yok, bu yuzden Cloudflare'de bir rate limiting kurali ekle: `errors.webgooh.tech` ve yol `/api/*/envelope/`, `/api/*/store/`, `/api/*/security/` icin IP basina dakikada makul bir ust sinir (basla: dakikada 300 istek), aksiyon Block 10 dakika. Gercek trafik gorunce ayarla.
5. Origin kilidi notu: `cfonly` tum Cloudflare IP araligina guvenir; baska bir Cloudflare musterisi sahte Host ve sahte `Cf-Access-Jwt-Assertion` basligiyla origin'e ulasabilir, Caddy basligin sadece varligina bakar (imza dogrulamaz). Guclu cozum: zone'da Authenticated Origin Pulls (ozel istemci sertifikasi) ve Caddy'de mTLS `client_auth`; bu zone ve host degisikligi, simdilik uygulanmadi.
6. Dogrulama (disaridan, Access oturumu olmadan):

   ```bash
   curl -s -o /dev/null -w '%{http_code}\n' https://errors.webgooh.tech/                 # 302 (Access girisi)
   curl -s -o /dev/null -w '%{http_code}\n' https://errors.webgooh.tech/api/0/projects/   # 302
   curl -s -o /dev/null -w '%{http_code}\n' -X POST https://errors.webgooh.tech/api/1/envelope/   # 401/403/404/400 olabilir (GlitchTip'ten gelir), 302 olmamali
   ```

   Access yol joker karakteri (`*`) bu bicimde calismazsa (envelope istegi 302 donerse) her proje icin tam yol (`/api/<id>/envelope/` vb.) ayri destination olarak eklenir.

## Yedek (Cronicle)

Gecelik "droplet backup" isi `/opt` altini tar'layip sifreli olarak `spaces-crypt:` uzerine yukluyor. Postgres'in tutarli kopyasi icin ona 15 dakika once calisan ayri bir is ekle:

| Alan | Deger |
| --- | --- |
| Baslik | `glitchtip backup` |
| Plugin | Shell Script (diger isler hangisini kullaniyorsa o, "droplet backup" ile ayni hedef) |
| Zamanlama | Her gun, "droplet backup" isinden 15 dakika once (saatini Cronicle'dan oku) |
| Script | `/opt/glitchtip/backup.sh` |
| Yeniden deneme | 1 |
| Basarisizlikta bildirim | "droplet backup" ile ayni |

`backup.sh`: `pg_dump -Fc`, `pg_restore --list` ile dogrulama, son 7 dosyayi tutar. "droplet backup" `/opt/glitchtip/backups` altini tar'ina alir, yani dump da sifreli off-host kopyaya girer. Cronicle'in host'ta `docker exec` yapabildigini, "droplet backup" isinin host komutlarini nasil calistirdigina bakarak teyit et.

Geri yukleme:

```bash
cd /opt/glitchtip
docker compose stop web
docker exec glitchtip-postgres dropdb -U glitchtip glitchtip
docker exec glitchtip-postgres createdb -U glitchtip glitchtip
docker exec glitchtip-postgres pg_restore -U glitchtip -d glitchtip --no-owner /backups/<dosya>.dump
docker compose up -d --wait
```

Off-host arsivden dump'i `rclone copy spaces-crypt:encrypted/droplet/YYYY/MM/<arsiv>` ile al (acw RUNBOOK.md, "Restore from the nightly backup").

## Yukseltme

GlitchTip `glitchtip/glitchtip:6` etiketinde kalir; ana surum degisimlerini https://glitchtip.com/blog/ uzerinden oku, kirici degisiklik olabilir.

```bash
cd /opt/glitchtip
./backup.sh
docker compose pull
docker compose up -d --wait
docker compose logs --tail 50 web
```

Migrasyonlar otomatik calisir. Sorun cikarsa `docker-compose.yml` icinde eski etikete don ve gerekirse yukaridaki geri yuklemeyi kullan. Postgres ana surumu (18) yukseltmesi otomatik degildir (dump, yeni surumle bos volume, restore); `postgres:18` etiketi bilerek sabit.

## Izleme

- Konteyner bellek/CPU: Beszel kendisi gorur (`glitchtip`, `glitchtip-postgres`). Her ikisinin `mem_limit` icinde kaldigini ilk hafta izle.
- Saglik: `docker compose ps` (healthcheck), loopback'ten `http://127.0.0.1:3020/_health/`.
- Uptime: Upbeat'te kalir; GlitchTip'te `GLITCHTIP_ENABLE_UPTIME=False`.
- Loglar 10 MB x 3 doner (compose'ta `logging`).

## Senden gereken

1. `free -m` sonucuna gore RAM karari (bu stack icin yaklasik 640 MB tavan).
2. Infisical projesi ve infisical-agent template girdisi.
3. `/opt/glitchtip` dosyalari ve `docker compose up -d --wait` (yukaridaki 1-5), sonra proxy PR'inin merge'i.
4. Cloudflare: DNS, bypass kapsaminin kontrolu, rate limiting kurali.
5. Cronicle `glitchtip backup` isi.
6. Port 3020'nin bos oldugunu ve `PORTAINER_TEAMS` degerini (acw ile ayni konvansiyon; kullanmiyorsan compose'taki `labels` blogunu sil) onayla.
