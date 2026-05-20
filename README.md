# AdGuard DNS + Nginx Proxy Manager

Homelab stack chạy trên Docker Desktop macOS:
- **AdGuard Home** — DNS resolver cho LAN, kiêm rewrite `*.ngon.lan` về host
- **Nginx Proxy Manager** — reverse proxy public mọi service local qua subdomain `.ngon.lan`
- **Demo** — `nginxdemos/hello` để verify pipeline

Client LAN trỏ DNS về host này → query `*.ngon.lan` được rewrite về `HOST_LAN_IP` → đi qua NPM (port 80/443) → tới container service. Query Internet forward về `8.8.8.8` / `1.1.1.1`.

## Quick reference

| Item | Value |
|---|---|
| HOST_LAN_IP | `192.168.110.69` |
| Local TLD | `*.ngon.lan` (wildcard rewrite về HOST_LAN_IP) |
| Docker network | `ngoner-net` (external bridge) |
| AdGuard UI | `http://adguard.ngon.lan` (qua NPM) hoặc `http://127.0.0.1:3000` (loopback backdoor, chỉ host) |
| NPM UI | `http://npm.ngon.lan` (qua self-proxy) hoặc `http://192.168.110.69:81` (fallback) |
| Demo service | `http://hello.ngon.lan` |

## Stack layout

```
adguard_dns/
├── adguard/          # AdGuard Home — port 53/TCP+UDP (LAN), 3000/TCP (loopback)
├── npm/              # Nginx Proxy Manager — port 80, 443, 81 (LAN)
├── demo/             # nginxdemos/hello — không expose port (chỉ qua ngoner-net)
├── scripts/          # backup/cleanup/promote shell script (chạy qua cron)
└── backups/          # output: Daily/, Weekly/, Monthly/, backup.log
```

## Operations

### Start tất cả
```bash
docker network create ngoner-net   # 1 lần, nếu chưa có
(cd adguard && docker compose up -d)
(cd npm && docker compose up -d)
(cd demo && docker compose up -d)
```

### Stop tất cả
```bash
(cd demo && docker compose down)
(cd npm && docker compose down)
(cd adguard && docker compose down)
```

### Logs
```bash
docker logs -f adguard-home
docker logs -f nginx-proxy-manager
docker logs -f demo-nginx
```

### Backup tự động (cron)

Stack có 3 script trong `scripts/` chạy qua cron, full backup `adguard/` + `npm/` mỗi ngày, rotation theo Daily/Weekly/Monthly.

**Schedule** (`crontab -l`):

| Giờ | Script | Mục đích |
|---|---|---|
| `0 12 * * *` (hàng ngày 12:00) | `backup.sh` | Tạo `Daily/backup-YYYYMMDD.tar.gz` |
| `5 12 1 * *` (ngày 1 mỗi tháng 12:05) | `promote.sh Monthly` | Copy backup hôm đó vào `Monthly/` |
| `10 12 * * 0` (Chủ Nhật 12:10) | `promote.sh Weekly` | Copy backup hôm đó vào `Weekly/` |
| `15 12 * * *` (hàng ngày 12:15) | `cleanup-daily.sh` | Xoá `Daily/` >3 ngày (Monthly/Weekly không động) |

**Retention** (auto-cleanup):
- `Daily/` — 3 ngày gần nhất (xoá bởi `cleanup-daily.sh`, sort theo mtime)
- `Weekly/` — 4 bản gần nhất (xoá bởi `promote.sh` ngay sau khi copy, sort theo filename)
- `Monthly/` — 3 bản gần nhất (xoá bởi `promote.sh` ngay sau khi copy, sort theo filename)

**Loại backup**: hot tar (không stop container). SQLite NPM có thể inconsistent nếu admin thao tác đúng lúc backup — xác suất thấp ở 12:00 trưa.

**Log**: `backups/backup.log` (append-only, không rotate; ~120 KB/năm, manual rotate khi cần).

**Test thủ công**:
```bash
scripts/backup.sh && cat backups/backup.log | tail -5
scripts/promote.sh Monthly      # hoặc Weekly
scripts/cleanup-daily.sh
```

**Caveat macOS**: cron không fire khi Mac sleep. Nếu thường để sleep buổi trưa → miss backup. Check log để biết cron có chạy không. Nếu cron không hoạt động dù Mac awake, thêm `/usr/sbin/cron` vào **System Settings → Privacy & Security → Full Disk Access**.

### Restore từ backup
```bash
(cd npm && docker compose down)
(cd adguard && docker compose down)

# Chọn 1 trong 3 nguồn:
tar xzf backups/Daily/backup-YYYYMMDD.tar.gz       # bản gần nhất (≤3 ngày)
tar xzf backups/Weekly/backup-YYYYMMDD.tar.gz      # bản CN
tar xzf backups/Monthly/backup-YYYYMMDD.tar.gz     # bản ngày 1

(cd adguard && docker compose up -d)
(cd npm && docker compose up -d)
```

⚠ `tar xzf` ghi đè trực tiếp `adguard/` + `npm/` trong project. Nếu cần giữ state hiện tại để so sánh, extract vào thư mục tạm trước.

## Thêm service mới (cheat sheet)

1. Tạo `<service>/docker-compose.yml`, attach `ngoner-net`, KHÔNG expose port:
   ```yaml
   services:
     <service>-<role>:
       image: <image>
       container_name: <service>-<role>
       restart: unless-stopped
       networks:
         - ngoner-net
   networks:
     ngoner-net:
       external: true
   ```
2. `(cd <service> && docker compose up -d)`
3. Trong NPM UI → Hosts → Proxy Hosts → Add:
   - Domain Names: `<sub>.ngon.lan`
   - Forward Hostname/IP: `<container_name>` (gõ tay)
   - Forward Port: `<internal_port>`
   - Block Common Exploits + Websockets Support: bật
4. Test: `curl http://<sub>.ngon.lan` từ client đã set DNS = `192.168.110.69`
5. DNS rewrite wildcard `*.ngon.lan` đã phủ — KHÔNG cần thêm rewrite riêng

## Troubleshooting

| Triệu chứng | Cách xử lý |
|---|---|
| LAN client không resolve được `*.ngon.lan` | Kiểm tra `dig @192.168.110.69 hello.ngon.lan +short`. Nếu fail từ chính máy DNS không trỏ về host, set lại DNS trên client |
| `502 Bad Gateway` từ NPM | `docker logs nginx-proxy-manager`. Container backend cùng `ngoner-net` chưa? `docker network inspect ngoner-net` |
| AdGuard UI không vào được qua `adguard.ngon.lan` | Backdoor: `http://127.0.0.1:3000` từ host. Hoặc check NPM proxy host `adguard.ngon.lan` còn enabled không |
| NPM UI không vào được qua `npm.ngon.lan` | Fallback: `http://192.168.110.69:81`. Self-proxy có thể stuck khi NPM tự reload — restart container `docker restart nginx-proxy-manager` |
| DNS hỏng cho toàn LAN | Docker Desktop tắt? `docker ps`. Restart: `(cd adguard && docker compose up -d)` |
| macOS DNS cache cứng đầu trên client | `sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder` |
| Browser bypass AdGuard (Chrome/Firefox DoH) | Disable DoH: Chrome `chrome://settings/security` → tắt "Use secure DNS"; Firefox `about:preferences#privacy` → DoH = Off |

## Tham chiếu

- Chi tiết kiến trúc + 11 bước setup: [PLAN.md](./PLAN.md)
- Phân kỳ 5 phase + AC + rollback: [PHASES.md](./PHASES.md)
- Quy tắc làm việc cho AI agent: [CLAUDE.md](./CLAUDE.md)
