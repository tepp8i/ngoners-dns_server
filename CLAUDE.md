# CLAUDE.md

File này dành cho Claude Code (và các AI agent khác) khi làm việc trong repo này. Đọc trước khi đề xuất hoặc thực hiện bất kỳ thay đổi nào.

## Mục đích dự án

Một stack homelab nhỏ chạy trên **Docker Desktop (macOS/Windows)** gồm:

- **AdGuard Home** — DNS resolver cho LAN, kiêm trả lời các local domain `*.ngon.lan` bằng DNS rewrite.
- **Nginx Proxy Manager (NPM)** — reverse proxy public mọi service local qua `http(s)://<sub>.ngon.lan`.
- **Demo service** — nginx hello world để verify end-to-end pipeline.

Mục tiêu thiết kế:

- Client trong LAN trỏ DNS về host này → query local `.ngon.lan` được rewrite về IP host → đi qua NPM → tới service container. Query Internet được forward về `8.8.8.8` / `1.1.1.1`.
- Mọi service quản lý bằng `docker compose`, mỗi service một thư mục riêng, chung 1 external bridge network `ngoner-net`.

Chi tiết kiến trúc, file layout, network design, và các bước triển khai cụ thể: xem **`PLAN.md`**. Phân kỳ thực thi theo 5 phase (Input / Output / Risks / Acceptance Criteria / Rollback): xem **`PHASES.md`**.

## Quyết định đã chốt (KHÔNG tự thay đổi nếu chưa hỏi)

- Host OS: **macOS / Windows Docker Desktop**, có IP tĩnh.
- HOST_LAN_IP: **`192.168.110.69`** (IP tĩnh trong LAN, dùng cho mọi DNS rewrite và client config).
- Layout: **2 file `docker-compose.yml` riêng biệt** (AdGuard và NPM), **chung 1 external network** `ngoner-net`.
- Local TLD: **`.lan`** (ví dụ `hello.ngon.lan`).
- Upstream DNS: **plain DNS 8.8.8.8, 1.1.1.1** — không DoH/DoT.
- AdGuard Web UI: đặt **sau NPM** tại `adguard.ngon.lan`, không expose port 80.
- Client LAN: cấu hình DNS **thủ công** trên từng máy, không động vào router DHCP.
- Backup: **tự động qua cron + 3 script trong `scripts/`**, full tar `adguard/` + `npm/` mỗi ngày 12:00, output vào `backups/{Daily,Weekly,Monthly}/`. Retention: Daily 3 ngày (auto-cleanup), Weekly/Monthly **không auto-cleanup**.

Nếu cần đổi bất kỳ điểm nào ở trên, **PHẢI hỏi user trước**.

## Nguyên tắc làm việc (BẮT BUỘC)

Đây là các nguyên tắc do chủ repo quy định. Áp dụng cho mọi tương tác trong dự án này:

1. **Luôn double-check output trước khi trình cho user review.**
   Đọc lại file/diff/lệnh bạn vừa tạo, đối chiếu với yêu cầu, sửa các điểm lệch trước khi báo "xong".

2. **Luôn xác nhận lại các điểm chưa rõ ràng — không bịa, không assume.**
   Khi yêu cầu của user mơ hồ, có nhiều cách hiểu, hoặc thiếu thông tin (IP, port, version, tên service…), DỪNG LẠI và hỏi. Không suy đoán giá trị, không "đoán hộ" rồi viết code dựa trên giả định.

3. **Luôn hỏi user review output, không tự nhảy sang bước tiếp theo.**
   Sau khi hoàn thành một artifact (plan, file, lệnh đã chạy), trình bày kết quả và hỏi user xác nhận trước khi đi tiếp.

4. **Không tự bắt đầu các tasks khác ngoài phạm vi yêu cầu.**
   User giao gì làm nấy. Không "tiện tay" refactor, không tự thêm feature, không tự chạy lệnh thay đổi state hệ thống (như `docker compose up`, sửa firewall, đổi DNS macOS…) nếu chưa được yêu cầu trực tiếp.

## Quy ước thư mục

```
adguard_dns/
├── CLAUDE.md         # file này — context + nguyên tắc làm việc
├── README.md         # operator-facing: quick ref, ops, backup, troubleshoot
├── PLAN.md           # plan chi tiết các bước triển khai
├── PHASES.md         # phân kỳ 5 phase: gate, AC, rollback
├── adguard/          # stack AdGuard Home
├── npm/              # stack Nginx Proxy Manager
├── demo/             # stack nginx demo (verify)
├── scripts/          # backup.sh, cleanup-daily.sh, promote.sh — cron driven
└── backups/          # output: Daily/, Weekly/, Monthly/, backup.log
```

Mỗi thư mục con tự chứa `docker-compose.yml` của riêng nó. Dữ liệu persist nằm trong các thư mục con (`conf/`, `work/`, `data/`, `letsencrypt/`) — KHÔNG commit nội dung runtime của các thư mục này nếu sau này repo lên git.

## Lưu ý kỹ thuật cố định

- `ngoner-net` là **external network**, phải tồn tại trước khi `docker compose up` bất kỳ stack nào. Tạo 1 lần: `docker network create ngoner-net`.
- Port 53 trên host PHẢI trống trước khi start AdGuard. Trên macOS thường không vấn đề (`mDNSResponder` dùng 5353), nhưng kiểm tra bằng `sudo lsof -nP -iTCP:53 -iUDP:53 | grep LISTEN`.
- DNS rewrite trong AdGuard phải trả về **IP LAN của host** (nơi NPM bind 80/443), KHÔNG trả về IP container — vì client LAN không nằm trong `ngoner-net`.
- AdGuard Web UI dùng port **3000** (không phải 80) để chừa 80 cho NPM. Sau Phase 5, port 3000 bind về `127.0.0.1` (loopback backdoor để recovery khi NPM hỏng), KHÔNG còn LAN-exposed.

## Quy ước đặt tên & cấu hình service

Khi thêm service mới vào stack, tuân thủ:

- Mỗi service một thư mục con cấp 1 (cùng cấp với `adguard/`, `npm/`).
- File compose tên cố định: `docker-compose.yml`.
- `container_name` đặt rõ ràng theo định dạng `<service>-<role>`, ví dụ: `adguard-home`, `nginx-proxy-manager`, `demo-nginx`. Tránh để Docker tự sinh tên (sẽ là `<thưmục>-<service>-1`).
- Tất cả container PHẢI attach `ngoner-net` (external) để NPM resolve được hostname theo `container_name`.
- KHÔNG expose port ra host nếu service chỉ phục vụ qua NPM — NPM truy cập nội bộ qua `ngoner-net`.
- Sau khi service up, thêm proxy host trong NPM UI: `<sub>.ngon.lan → <container_name>:<internal_port>`. DNS rewrite wildcard `*.ngon.lan` đã phủ sẵn, KHÔNG cần thêm rewrite riêng.
- Admin UI của NPM cũng access qua self-proxy `npm.ngon.lan` (NPM proxy chính nó về `nginx-proxy-manager:81`). Port `81` vẫn giữ LAN-exposed làm fallback — KHÔNG restrict về loopback vì circular dependency khi NPM hỏng.

## Khi user yêu cầu thao tác có rủi ro

Các thao tác sau **luôn xác nhận lại trước khi chạy**:

- `docker compose down -v` (xóa volume → mất config AdGuard, mất proxy hosts NPM).
- Sửa file `AdGuardHome.yaml` trực tiếp (thay vì dùng UI).
- Đổi network của container đang chạy.
- Mọi thao tác động vào DNS hệ điều hành host hoặc firewall.
