# Kế hoạch triển khai AdGuard Home + Nginx Proxy Manager cho homelab

## Context

Dự án này dựng một DNS server local cho homelab chạy trên Docker Desktop (macOS/Windows). AdGuard Home đóng vai trò resolver: nếu query thuộc local domain (`*.ngon.lan`) thì trả về IP của host (nơi NPM listen 80/443) để client đi qua reverse proxy; nếu là domain công cộng thì forward sang `8.8.8.8` / `1.1.1.1`. NPM (Nginx Proxy Manager) cũng được dựng cùng dịp này. Mục tiêu cuối: client trong LAN truy cập được `hello.ngon.lan` (test bằng nginx demo) và AdGuard giải được tên miền Internet như bình thường.

Quyết định đã chốt:
- **Host**: macOS / Windows Docker Desktop, đã có IP tĩnh trong LAN
- **HOST_LAN_IP**: `192.168.110.69`
- **Layout**: 2 file `docker-compose.yml` riêng (AdGuard và NPM), chung 1 external bridge network
- **Local TLD**: `.lan`, ví dụ `hello.ngon.lan`, `adguard.ngon.lan`
- **Upstream DNS**: plain DNS `8.8.8.8`, `1.1.1.1` (không DoH/DoT)
- **AdGuard Web UI**: đặt sau NPM tại `adguard.ngon.lan` (không expose 80)
- **Client LAN**: cấu hình DNS thủ công, không động vào router DHCP
- **End-to-end test**: dựng 1 nginx demo và truy cập `hello.ngon.lan`

## Architecture

```
┌────────────────────┐
│ Client trong LAN   │  /etc/resolver hoặc System DNS = <HOST_LAN_IP>
└─────────┬──────────┘
          │ 1) DNS query: hello.ngon.lan
          ▼
┌────────────────────────────────────────┐
│ AdGuard Home (container)               │
│  listen 0.0.0.0:53 (TCP/UDP)           │
│  ─ DNS rewrite *.ngon.lan → HOST_LAN_IP│
│  ─ Upstream khác: 8.8.8.8, 1.1.1.1     │
└─────────┬──────────────────────────────┘
          │ 2) Trả về HOST_LAN_IP
          ▼
┌────────────────────┐
│ Client: HTTP GET   │  http://hello.ngon.lan → HOST_LAN_IP:80
└─────────┬──────────┘
          ▼
┌────────────────────────────────────────┐
│ NPM (container) — host:80/443/81       │
│  proxy_host hello.ngon.lan               │
│   → demo-nginx:80 (qua ngoner-net)    │
│  proxy_host adguard.ngon.lan           │
│   → adguard-home:3000                  │
└─────────┬──────────────────────────────┘
          ▼
┌────────────────────┐
│ demo-nginx / app   │
└────────────────────┘
```

Lý do DNS rewrite trỏ về **HOST_LAN_IP** (không phải IP container NPM): client trong LAN không nằm trong `ngoner-net`, nên chỉ tiếp cận được NPM qua port mapping của host.

## File layout

Đặt tại `/Users/svc_ngon/Services/adguard_dns/`:

```
adguard_dns/
├── CLAUDE.md                  # context + nguyên tắc làm việc cho AI agent
├── PLAN.md                    # file này — chi tiết các bước triển khai
├── PHASES.md                  # phân kỳ 5 phase (gate, AC, rollback)
├── adguard/
│   ├── docker-compose.yml
│   ├── conf/                  # bind mount → /opt/adguardhome/conf
│   └── work/                  # bind mount → /opt/adguardhome/work
├── npm/
│   ├── docker-compose.yml
│   ├── data/                  # bind mount → /data
│   └── letsencrypt/           # bind mount → /etc/letsencrypt
└── demo/
    └── docker-compose.yml     # nginxdemos/hello để verify
```

## Network design

- **External network**: `ngoner-net` (bridge), tạo trước bằng `docker network create ngoner-net`
- Cả AdGuard, NPM, demo cùng attach `ngoner-net` để gọi nhau bằng service name
- Port mapping ra host:
  - **AdGuard**: `53:53/tcp`, `53:53/udp`, **`3000:3000/tcp` (chỉ trong giai đoạn setup ban đầu — gỡ bỏ sau khi NPM hoạt động)**
  - **NPM**: `80:80`, `443:443`, `81:81`
  - **demo**: không expose ra host, chỉ ra `ngoner-net`

## Các bước thực hiện

### Bước 0 — Pre-flight (BẮT BUỘC trên macOS/Windows)

1. Xác định `HOST_LAN_IP` (IP tĩnh của máy trong LAN). Ghi nhớ giá trị này — sẽ dùng nhiều lần.
2. Kiểm tra port trống trên host (sẽ chạy 1 lần bằng tay):
   - `sudo lsof -nP -iTCP:53 -iUDP:53 | grep LISTEN`
   - `sudo lsof -nP -iTCP:80,443,81,3000 | grep LISTEN`
   - Nếu port 53 bị chiếm (hiếm trên macOS, vì `mDNSResponder` dùng 5353), cần dừng tiến trình đó trước.
3. Cho phép Docker nhận traffic vào trên macOS Firewall (System Settings → Network → Firewall → Options → cho phép `com.docker.backend`).
4. **Lưu ý Docker Desktop 4.48.0+ regression**: query DNS từ chính host về `127.0.0.1:53` có thể fail. Query từ LAN client tới `HOST_LAN_IP:53` vẫn ổn. Nếu cần test từ chính host, thêm `"kernelForUDP": false` vào file settings rồi restart Docker:
   - **macOS**: `~/Library/Group Containers/group.com.docker/settings.json`
   - **Windows**: `%APPDATA%\Docker\settings.json` (mở bằng `notepad %APPDATA%\Docker\settings.json`)

### Bước 1 — Tạo external network

```bash
docker network create ngoner-net
```

### Bước 2 — Viết `adguard/docker-compose.yml`

```yaml
services:
  adguard:
    image: adguard/adguardhome:latest
    container_name: adguard-home
    restart: unless-stopped
    ports:
      - "53:53/tcp"
      - "53:53/udp"
      - "3000:3000/tcp"      # tạm thời cho initial wizard, gỡ ở Bước 11
    volumes:
      - ./work:/opt/adguardhome/work
      - ./conf:/opt/adguardhome/conf
    networks:
      - ngoner-net

networks:
  ngoner-net:
    external: true
```

Khởi động: `cd adguard && docker compose up -d`.

### Bước 3 — Initial setup AdGuard (qua wizard)

1. Mở `http://localhost:3000` (hoặc `http://<HOST_LAN_IP>:3000`).
2. Trong wizard:
   - **Admin Web Interface**: listen `All interfaces`, port **3000**.
     > ⚠ BẮT BUỘC chọn đúng `3000` để khớp với mapping `3000:3000` trong `docker-compose.yml`. Nếu chọn port khác (80, 8080, …) thì container sẽ listen port đó nội bộ, nhưng host vẫn map 3000 → 3000 → không tới đâu cả, UI sẽ "im lặng" không vào được.
   - **DNS server**: listen `All interfaces`, port **53**.
3. Tạo user/password admin.
4. Sau wizard, vào **Settings → DNS settings**:
   - **Upstream DNS servers**: `8.8.8.8`, `1.1.1.1`
   - **Bootstrap DNS servers**: `1.1.1.1`, `8.8.8.8`
   - Lưu.

### Bước 4 — Viết `npm/docker-compose.yml`

```yaml
services:
  npm:
    image: jc21/nginx-proxy-manager:latest
    container_name: nginx-proxy-manager
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "81:81"
    volumes:
      - ./data:/data
      - ./letsencrypt:/etc/letsencrypt
    networks:
      - ngoner-net

networks:
  ngoner-net:
    external: true
```

Khởi động: `cd npm && docker compose up -d`.

Mở `http://localhost:81`. Lần đầu vào, NPM **chạy setup wizard** (không phải form login thông thường):

1. Login tạm với `admin@example.com` / `changeme` (form login mặc định).
2. NPM tự động chuyển sang trang "Edit User" yêu cầu nhập **tên đầy đủ, tên hiển thị, email mới**.
3. Bước tiếp theo: form "Change Password" yêu cầu nhập **password hiện tại = `changeme`** và **password mới**.
4. Sau khi đổi xong, đăng nhập lại bằng email + password mới.

Nếu container vừa up < 1 phút mà thấy 502 / "Bad Gateway", chờ thêm 30-60s (DB SQLite đang init).

### Bước 5 — Tạo proxy host cho AdGuard UI

Trong NPM → **Hosts → Proxy Hosts → Add Proxy Host**:
- **Domain Names**: `adguard.ngon.lan`
- **Scheme**: `http`
- **Forward Hostname / IP**: `adguard-home` (service name trong `ngoner-net`)
- **Forward Port**: `3000`
- Bật **Block Common Exploits**, **Websockets Support**
- Save

(Sẽ gỡ port 3000 khỏi host expose ở **Bước 11**, sau khi đã verify mọi thứ.)

### Bước 6 — Viết `demo/docker-compose.yml`

```yaml
services:
  demo-nginx:
    image: nginxdemos/hello:plain-text
    container_name: demo-nginx
    restart: unless-stopped
    networks:
      - ngoner-net

networks:
  ngoner-net:
    external: true
```

Khởi động: `cd demo && docker compose up -d`.

### Bước 7 — Proxy host cho `hello.ngon.lan`

Trong NPM thêm proxy host:
- **Domain Names**: `hello.ngon.lan`
- **Forward Hostname / IP**: `demo-nginx`
- **Forward Port**: `80`
- Save

### Bước 8 — Thêm DNS rewrite trong AdGuard

Vào **Filters → DNS rewrites → Add DNS rewrite**:
- **Domain**: `*.ngon.lan`
- **Answer**: `<HOST_LAN_IP>`
- Save

Wildcard sẽ phủ luôn `adguard.ngon.lan`, `hello.ngon.lan`, và mọi local host sau này.

### Bước 9 — Cấu hình DNS trên client test

Trên Mac client (làm thủ công như đã quyết định):
- **System Settings → Network → (chọn interface) → Details → DNS**
- Thêm `<HOST_LAN_IP>`, xoá các DNS khác để chắc.

### Bước 10 — Verify end-to-end

Chạy toàn bộ bảng **Verification** ở mục bên dưới. Tất cả phải pass mới sang Bước 11.

### Bước 11 — Hardening: gỡ port 3000 khỏi expose

Sau khi `http://adguard.ngon.lan` đã chạy được qua NPM:
- Sửa `adguard/docker-compose.yml`, xoá dòng `- "3000:3000/tcp"`.
- `cd adguard && docker compose up -d` để áp dụng.
- AdGuard UI từ đây chỉ truy cập được qua `http://adguard.ngon.lan` (qua NPM).

## Verification (test end-to-end)

Chạy lần lượt, **PHẢI** pass hết trước khi coi là xong:

| Test | Lệnh | Kỳ vọng |
| --- | --- | --- |
| Local domain resolve | `dig @<HOST_LAN_IP> hello.ngon.lan +short` | Trả về `<HOST_LAN_IP>` |
| AdGuard UI domain resolve | `dig @<HOST_LAN_IP> adguard.ngon.lan +short` | Trả về `<HOST_LAN_IP>` |
| Public DNS forward | `dig @<HOST_LAN_IP> google.com +short` | Trả về IP của Google (1 hoặc nhiều) |
| HTTP qua NPM (demo) | `curl -sI -H "Host: hello.ngon.lan" http://<HOST_LAN_IP>` | `HTTP/1.1 200 OK`, header `Server: nginx` |
| HTTP qua NPM (UI) | `curl -sI -H "Host: adguard.ngon.lan" http://<HOST_LAN_IP>` | `HTTP/1.1 200 OK` hoặc 302 redirect AdGuard |
| Từ client đã set DNS | `curl http://hello.ngon.lan` | HTML "Server address: ..." từ nginxdemos/hello |
| Query log | UI AdGuard → Query Log | Xuất hiện các query vừa test |

## Critical files cần tạo

- `/Users/svc_ngon/Services/adguard_dns/adguard/docker-compose.yml`
- `/Users/svc_ngon/Services/adguard_dns/npm/docker-compose.yml`
- `/Users/svc_ngon/Services/adguard_dns/demo/docker-compose.yml`

Các thư mục `conf/`, `work/`, `data/`, `letsencrypt/` Docker sẽ tự tạo khi mount.

## Caveats & rủi ro

1. **Host phải luôn bật**: nếu Docker Desktop tắt, toàn LAN (các client đã trỏ DNS về máy này) sẽ mất Internet. Lab/test thì ổn, nhưng đừng push cấu hình này lên router DHCP cho cả nhà dùng.
2. **Port 53 trên macOS**: thường trống, nhưng nếu có cài Pi-hole CLI, dnsmasq, hoặc Internet Sharing, sẽ xung đột.
3. **Docker Desktop 4.48.0 regression** (đã nêu ở Bước 0): không ảnh hưởng LAN client, chỉ ảnh hưởng khi test từ chính host về `127.0.0.1:53`.
4. **HTTPS local**: plan này dùng HTTP. Muốn HTTPS cho `.lan` cần local CA tự ký (đã ngoài scope; có thể bổ sung sau).
5. **`*.ngon.lan` wildcard**: nếu sau này muốn 1 service trỏ ra IP khác (không qua NPM), thêm DNS rewrite cụ thể (ví dụ `printer.ngon.lan → 192.168.x.y`) — rewrite cụ thể sẽ override wildcard.
6. **Image tag `:latest`**: các compose ở trên đều dùng `:latest` cho gọn. Hệ quả: `docker compose pull` lần sau có thể kéo version khác → có thể vỡ cấu hình (đặc biệt AdGuard schema đổi giữa minor versions). Khuyến nghị pin version: `adguard/adguardhome:v0.107.x`, `jc21/nginx-proxy-manager:2.x.x`, `nginxdemos/hello:plain-text` (tag này đã cố định). Nếu giữ `:latest`, chấp nhận rủi ro và backup `adguard/conf/AdGuardHome.yaml` + `npm/data/` trước mỗi lần `pull`.
7. **Query Log của AdGuard hiển thị IP NAT, không phải IP thật của LAN client**: trên Docker Desktop, mọi query đi qua bridge của Docker → AdGuard thấy source IP = gateway của bridge (thường `172.17.0.1` hoặc `192.168.65.1`), không phải IP thật của Mac/iPhone client trong LAN. Đây không phải bug — là kiến trúc Docker Desktop trên macOS/Windows. Trên Linux với `network_mode: host` mới thấy IP thật, nhưng mode đó không support trên Docker Desktop.
