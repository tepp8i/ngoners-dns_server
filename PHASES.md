# PHASES.md — Phân kỳ triển khai

Tài liệu này chia kế hoạch trong `PLAN.md` thành **5 phase** có gate rõ ràng. Mỗi phase có Input / Output / Cần làm rõ / Risks / Testing & Acceptance Criteria / Rollback.

**Nguyên tắc giữa các phase** (theo `CLAUDE.md`):
- Không sang phase sau nếu Acceptance Criteria phase trước chưa pass đủ.
- Mọi mục "Cần làm rõ" của phase tiếp theo PHẢI được user xác nhận trước khi implement.

---

## Phase 1 — Foundation & Pre-flight

**Goal:** Đảm bảo môi trường host sạch và sẵn sàng nhận stack.

**Input:**
- Máy host (Docker Desktop đã chạy).
- Quyền sudo trên host để kiểm tra port.

**Output:**
- Giá trị `HOST_LAN_IP` được xác định và ghi lại.
- Các port `53`, `80`, `443`, `81`, `3000` đã verify trống.
- macOS Firewall đã cho phép `com.docker.backend` (nếu áp dụng).
- External docker network `ngoner-net` (bridge) đã tồn tại.

**Cần làm rõ trước khi bắt đầu (BLOCKER):**
1. `HOST_LAN_IP` cụ thể là gì? (cần con số chính xác, ví dụ `192.168.1.50`)
2. Host chính xác là macOS hay Windows? (ảnh hưởng lệnh kiểm tra firewall)
3. Hiện có cài Pi-hole / dnsmasq / Internet Sharing không? (chiếm port 53)
4. Phiên bản Docker Desktop bao nhiêu? (≥4.48.0 có regression DNS từ host)

**Risks:**
- Port 53 bị mDNSResponder hoặc service khác chiếm → AdGuard không up được.
- macOS Firewall block inbound 53/80/443 → LAN không truy cập được.
- HOST_LAN_IP đổi theo DHCP → toàn hệ thống đứt.
- `ngoner-net` đã tồn tại từ project khác → tránh xung đột tên.

**Testing & Acceptance Criteria:**
- `sudo lsof -nP -iTCP:53 -iUDP:53 | grep LISTEN` → **không có dòng nào**.
- `sudo lsof -nP -iTCP:80,443,81,3000 | grep LISTEN` → **không có dòng nào**.
- `docker network ls | grep ngoner-net` → có dòng `ngoner-net   bridge   local`.
- `ipconfig getifaddr en0` (macOS) hoặc `ipconfig` (Windows) → trùng với `HOST_LAN_IP` đã xác định.

**Rollback:**
- `docker network rm ngoner-net`.
- Hoàn nguyên thay đổi firewall trên System Settings (nếu đã thêm rule).
- Không có file/container nào tạo ra ở phase này → rollback rất nhẹ.

---

## Phase 2 — AdGuard Home (DNS resolver)

**Goal:** Có một resolver hoạt động được, forward query Internet ra `8.8.8.8` / `1.1.1.1`.

**Input:**
- Phase 1 hoàn tất.
- `HOST_LAN_IP` đã có.

**Output:**
- File `adguard/docker-compose.yml` (theo template `PLAN.md` Bước 2).
- Container `adguard-home` chạy, listen `53/tcp+udp` và `3000/tcp` ra host.
- Wizard đã chạy xong: admin UI port **3000** (không phải 80), DNS port 53, user/pass admin đã tạo.
- Upstream DNS = `8.8.8.8`, `1.1.1.1`; bootstrap = `1.1.1.1`, `8.8.8.8`.

**Cần làm rõ trước khi bắt đầu:**
1. Username + password admin AdGuard sẽ đặt là gì? (hoặc tự sinh và lưu vào password manager)
2. Có muốn bật DHCP server của AdGuard không? (mặc định: **không**, vì đã có router DHCP)
3. Volumes dùng bind mount `./conf` `./work` (đã chọn) — xác nhận không đổi sang named volume.

**Risks:**
- Wizard chọn port admin ≠ 3000 → port mapping `3000:3000` trong compose không trỏ tới UI (container nội bộ listen port khác). Phải sửa lại trong wizard, hoặc đổi mapping (ví dụ `3000:80`), hoặc sửa `AdGuardHome.yaml` tay.
- Lần đầu pull image chậm / mạng không ra Internet → up fail.
- Container không có quyền bind port 53 (Docker Desktop hiếm khi gặp, nhưng có thể).
- Cấu hình DNS upstream không lưu được nếu wizard chưa hoàn tất.

**Testing & Acceptance Criteria:**
- `docker ps --filter name=adguard-home --format '{{.Status}}'` → `Up ...`.
- `dig @<HOST_LAN_IP> google.com +short` → trả về ít nhất 1 IP.
- `dig @<HOST_LAN_IP> example.com +short` → trả về 1 IP.
- `curl -sI http://<HOST_LAN_IP>:3000` → `HTTP/1.1 200 OK` (login page).
- Trong UI AdGuard, Query Log thấy các query test ở trên.

**Rollback:**
- `cd adguard && docker compose down`.
- Nếu cần reset hoàn toàn để wizard chạy lại: `rm -rf adguard/conf adguard/work`.
- Không ảnh hưởng tới network `ngoner-net` ở Phase 1.

---

## Phase 3 — Nginx Proxy Manager

**Goal:** Có reverse proxy chạy được, admin UI truy cập được.

**Input:**
- Phase 2 hoàn tất (AdGuard đang up).
- Port 80, 443, 81 trên host vẫn trống (đã verify ở Phase 1).

**Output:**
- File `npm/docker-compose.yml` (theo `PLAN.md` Bước 4).
- Container `nginx-proxy-manager` chạy, expose 80/443/81.
- Đăng nhập NPM thành công, đã đổi email + password mặc định.
- Proxy host `adguard.ngon.lan → adguard-home:3000` đã tạo (chưa test được vì chưa có DNS rewrite, để Phase 4).

**Cần làm rõ trước khi bắt đầu:**
1. Email + password admin mới cho NPM là gì? (mặc định ban đầu `admin@example.com` / `changeme` — bắt buộc đổi).
2. Có muốn dùng SQLite (mặc định) hay tách MySQL/Postgres? (Khuyến nghị SQLite cho homelab nhỏ).
3. Pin version image `jc21/nginx-proxy-manager` cụ thể (ví dụ `2.11.3`) hay chấp nhận `:latest`? (Cùng câu hỏi áp dụng cho `adguard/adguardhome` ở Phase 2 — quyết định 1 lần cho cả stack).

**Risks:**
- Container NPM mất 1-2 phút khởi tạo DB lần đầu → vào sớm sẽ thấy 502, dễ nhầm là hỏng.
- Bind 80/443 fail nếu có service khác (Apache, AirPlay Receiver trên macOS — port 5000 thường, không phải 80, nhưng vẫn check).
- Tạo proxy host trỏ tới `adguard-home` mà 2 container không cùng network → 502.

**Testing & Acceptance Criteria:**
- `docker ps --filter name=nginx-proxy-manager --format '{{.Status}}'` → `Up ...`.
- `curl -sI http://<HOST_LAN_IP>:81` → `HTTP/1.1 200 OK` (login page NPM).
- Login với credential mới thành công.
- `docker exec nginx-proxy-manager getent hosts adguard-home` → trả về IP của container AdGuard (xác nhận 2 container thấy nhau qua `ngoner-net`).
- Proxy host `adguard.ngon.lan` đã được tạo và bật (status "enabled" trong UI — NPM không active-probe, "Online" chỉ là cờ enable).
- Verify thực sự bằng: `docker exec nginx-proxy-manager wget -qO- http://adguard-home:3000 | head -c 200` → trả về HTML chứa "AdGuard Home".

**Rollback:**
- `cd npm && docker compose down`.
- Nếu cần reset hoàn toàn: `rm -rf npm/data npm/letsencrypt`.
- AdGuard không bị ảnh hưởng.

---

## Phase 4 — Local domain wiring (demo + hello + DNS rewrite + client)

**Goal:** Pipeline DNS → reverse proxy → service hoàn chỉnh cho `hello.ngon.lan`.

**Input:**
- Phase 3 hoàn tất (NPM up, proxy host adguard đã có).

**Output:**
- File `demo/docker-compose.yml` + container `demo-nginx` chạy trên `ngoner-net`.
- Proxy host `hello.ngon.lan → demo-nginx:80` trong NPM.
- DNS rewrite trong AdGuard: `*.ngon.lan → <HOST_LAN_IP>`.
- 1 client test đã cấu hình DNS = `HOST_LAN_IP`.

**Cần làm rõ trước khi bắt đầu:**
1. Image demo cụ thể: `nginxdemos/hello:plain-text` (`PLAN.md` đề xuất) hay khác?
2. Wildcard `*.ngon.lan` có ổn không, hay muốn rewrite cụ thể `hello.ngon.lan` + `adguard.ngon.lan`? (Wildcard tiện hơn cho tương lai).
3. Client test đầu tiên là máy nào? (cần biết để hướng dẫn flush DNS cache đúng cách).
4. Có muốn lock-down NPM proxy host chỉ cho LAN IP range không (ACL)? (Có thể skip cho homelab).

**Risks:**
- DNS rewrite trỏ về IP container NPM thay vì host IP → client LAN không tới được.
- Wildcard rewrite chặn luôn các subdomain Internet hợp lệ trùng `.ngon.lan` (TLD `.lan` không hợp lệ trên Internet nên rủi ro này gần như 0).
- macOS DNS cache cứng đầu → cần `sudo dscacheutil -flushcache; sudo killall -HUP mDNSResponder`.
- Browser cache HSTS hoặc DoH built-in (Firefox/Chrome) → bỏ qua AdGuard. **Mitigation**:
  - Chrome / Edge: `chrome://settings/security` → tắt "Use secure DNS".
  - Firefox: `about:preferences#privacy` → cuộn xuống "DNS over HTTPS" → đặt "Off" (hoặc "Default Protection" + tắt enable DoH).
  - Safari: mặc định không bật DoH, không cần làm gì.
  - Test bằng `curl` (không dính DoH browser) trước khi đổ lỗi cho stack.
- Demo container chưa join `ngoner-net` → NPM không resolve được hostname.

**Testing & Acceptance Criteria:**

| # | Test | Kỳ vọng |
| - | - | - |
| 1 | `dig @<HOST_LAN_IP> hello.ngon.lan +short` | trả về `<HOST_LAN_IP>` |
| 2 | `dig @<HOST_LAN_IP> adguard.ngon.lan +short` | trả về `<HOST_LAN_IP>` |
| 3 | `dig @<HOST_LAN_IP> google.com +short` | vẫn trả về IP Google (không vỡ public DNS) |
| 4 | `curl -sI -H "Host: hello.ngon.lan" http://<HOST_LAN_IP>` | `200 OK`, `Server: nginx` |
| 5 | `curl -sI -H "Host: adguard.ngon.lan" http://<HOST_LAN_IP>` | `200 OK` hoặc 302 |
| 6 | Trên client đã set DNS: `curl http://hello.ngon.lan` | HTML "Server address..." từ nginxdemos/hello |
| 7 | Trên client đã set DNS: trình duyệt mở `http://adguard.ngon.lan` | UI AdGuard hiện ra |
| 8 | Query Log AdGuard | thấy các query từ test 1-7 |

**Acceptance:** **toàn bộ 8 test pass.** Một test fail → không sang Phase 5.

**Rollback:**
- Xoá DNS rewrite trong AdGuard UI.
- Xoá proxy host `hello.ngon.lan` trong NPM UI.
- `cd demo && docker compose down`.
- Hoàn nguyên DNS trên client (về DHCP-assigned hoặc DNS cũ).
- AdGuard + NPM tiếp tục chạy bình thường.

---

## Phase 5 — Hardening & Bàn giao

**Goal:** Khoá UI AdGuard chỉ truy cập qua NPM, đóng băng cấu hình, ghi chú vận hành.

**Input:**
- Phase 4 pass toàn bộ acceptance.

**Output:**
- `adguard/docker-compose.yml` đổi binding `"3000:3000/tcp"` → `"127.0.0.1:3000:3000/tcp"` (loopback backdoor, không LAN-exposed).
- Container AdGuard đã `up -d` áp dụng cấu hình mới.
- File `README.md` ngắn ghi `HOST_LAN_IP`, các URL local, lệnh start/stop, backup automation (cron + scripts), troubleshooting.
- Backup automation: 3 script trong `scripts/` (backup.sh, cleanup-daily.sh, promote.sh) + 4 cron jobs (daily backup 12:00, monthly promote ngày 1, weekly promote CN, cleanup >3 ngày). Output `backups/{Daily,Weekly,Monthly}/`.
- NPM admin UI có thêm self-proxy `npm.ngon.lan` (port 81 vẫn LAN-exposed làm fallback).

**Cần làm rõ trước khi bắt đầu:**
1. Có muốn giữ "cửa sau" `127.0.0.1:3000` (chỉ host local) phòng khi NPM hỏng? Nếu có, đổi thành `"127.0.0.1:3000:3000"` thay vì xoá hẳn.
2. Có cần file `README.md` không, hay `PLAN.md` + `CLAUDE.md` đã đủ.

**Risks:**
- Sau khi đóng port 3000, nếu NPM hỏng → mất UI AdGuard. Recovery cần edit compose và up lại (mất ~30s, không nghiêm trọng).
- Quên `docker compose up -d` sau khi sửa file → cấu hình không áp dụng.

**Testing & Acceptance Criteria:**
- `curl -sI --max-time 3 http://<HOST_LAN_IP>:3000` → **connection refused** hoặc timeout (LAN không access được).
- `curl -sI http://127.0.0.1:3000` → `200 OK` hoặc 302 (backdoor loopback vẫn hoạt động từ host).
- `curl -sI -H "Host: adguard.ngon.lan" http://<HOST_LAN_IP>` → vẫn `200 OK` hoặc 302 (vào được qua NPM).
- Trên client đã set DNS: trình duyệt mở `http://adguard.ngon.lan` → UI hiện như cũ.
- `docker port adguard-home | grep 3000` → có dòng `3000/tcp -> 127.0.0.1:3000` (chỉ loopback, không `0.0.0.0`).
- `docker port adguard-home | grep 53` → có dòng `53/tcp -> 0.0.0.0:53` (hoặc tương tự) và dòng cho `53/udp`.

**Rollback:**
- Mở `adguard/docker-compose.yml`, thêm lại dòng `"3000:3000/tcp"` (hoặc `"127.0.0.1:3000:3000"`).
- `cd adguard && docker compose up -d`.
- Sau ~5s, `http://<HOST_LAN_IP>:3000` truy cập lại được.

---

## Tóm tắt thứ tự & gate

```
Phase 1 ─► Phase 2 ─► Phase 3 ─► Phase 4 ─► Phase 5
   │          │          │          │          │
   gate:     gate:      gate:      gate:      gate:
   network   dig        UI NPM     8/8 test   port 3000
   + ports   google     :81 OK     pass       đóng
   sạch      OK
```
