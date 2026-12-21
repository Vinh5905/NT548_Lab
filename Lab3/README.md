# NT548 • Lab 3 — Giám sát ba microservice trên Kubernetes

Môi trường triển khai gồm Windows x64, **PowerShell 7.2+** và Docker Desktop chạy Linux containers trên WSL2. Kind tạo cluster riêng. Dockerfile sử dụng hai package Flask từ `Lab2/bai3_jenkins/services`, nên cần giữ nguyên cấu trúc repo. Python chạy trong container.

## 1. Chuẩn bị một lần

1. Mở Docker Desktop, đợi Engine running. Nếu máy thiếu RAM, đóng bớt ứng dụng và dùng truy vấn lịch sử thay cho việc tải lại liên tục. Kiểm tra Internet, cổng local 8443 còn trống và chưa có cluster Kind tên lab3 của dự án khác.
2. Chuẩn bị [Slack Incoming Webhook](https://api.slack.com/messaging/webhooks) gắn với kênh thử nghiệm, Gmail có xác minh hai bước và [App Password](https://myaccount.google.com/apppasswords), địa chỉ nhận email. Chọn kênh và hộp thư cho phép gửi cảnh báo thử. Không dùng mật khẩu đăng nhập Gmail.
3. Mở Notepad bằng **Run as administrator**, mở `C:\Windows\System32\drivers\etc\hosts`, thêm dòng dưới nếu chưa có. Lưu đúng file không có đuôi .txt. Chỉ thao tác hosts cần quyền quản trị.

```text
127.0.0.1 prometheus.lab3.test grafana.lab3.test alertmanager.lab3.test
```

Trong PowerShell thường, từ thư mục gốc repo:

```powershell
Set-Location Lab3
docker info --format '{{.OSType}}'
./tools.ps1
```

Kết quả Docker cần là `linux`. Có thể bỏ qua tools.ps1 nếu đã có đủ ba exe tại `../.local/lab3-tools`. Script kiểm tra SHA256 trước khi cài local. Kind v0.27.0, node Kubernetes và kubectl v1.32.2, Helm v3.18.6, Cilium 1.17.6, cert-manager v1.17.2, kube-prometheus-stack **69.8.2**. Xem `cluster/versions.psd1`, `cluster/kind.yaml`, `cluster/values.yaml`.

## 2. Triển khai và tạo dữ liệu

Các lệnh bên dưới chạy trong thư mục `Lab3`. Trong mỗi cửa sổ PowerShell mới, mở thư mục gốc của repo rồi chạy:

```powershell
Set-Location ./Lab3
```

**Cửa sổ A** — triển khai. Khi được hỏi, đặt mật khẩu Grafana tối thiểu 10 ký tự, nhập Gmail gửi, email nhận, webhook Slack và App Password theo thứ tự. Ba giá trị bí mật được che khi nhập. Không chụp phần nhập liệu.

```powershell
./lab.ps1 deploy
./lab.ps1 demo
./lab.ps1 metrics
```

Deploy tạo cluster riêng, cài Cilium thay kube-proxy, cert-manager, stack monitoring, TLS và ứng dụng, nạp dashboard và rule. Các Secret được tạo qua stdin. Kubeconfig riêng nằm trong `../.local/lab3-tools/lab3.yaml`. Giữ kín file này. Lệnh demo tạo một user rồi tạo order cho đúng ID vừa nhận. Dữ liệu lưu trong bộ nhớ và mất khi Pod được thay thế.

**Cửa sổ B** — tạo traffic bình thường trong 30 phút. Có thể chạy lại khi hết giờ.

```powershell
./lab.ps1 normal -Seconds 1800
```

**Cửa sổ A** — đợi 60–90 giây cho Prometheus thu mẫu rồi chạy:

```powershell
./lab.ps1 status
./lab.ps1 check
```

Kỳ vọng ba HTTP 200, ba service có health up, ba rule có health ok. `check` dùng curl --resolve tới 127.0.0.1 qua Cilium và bỏ kiểm tra tin cậy CA tự ký cho lab. Vẫn cần mở bằng trình duyệt để xác nhận hosts và xem chứng chỉ.

| Giao diện | Mở trên trình duyệt |
|---|---|
| Prometheus | [Targets](https://prometheus.lab3.test:8443/targets) · [Alerts](https://prometheus.lab3.test:8443/alerts) · [Truy vấn](https://prometheus.lab3.test:8443/) |
| Alertmanager | [Alerts](https://alertmanager.lab3.test:8443/) |
| Grafana | [Dashboards](https://grafana.lab3.test:8443/dashboards) · đăng nhập admin với mật khẩu đã đặt |

Chỉ chấp nhận cảnh báo self-signed của đúng ba hostname local này. Xem chứng chỉ có ba tên trong SAN. Cổng 8443 trên loopback đi tới NodePort 30443, Cilium chọn backend theo hostname. Không cần port-forward.

## 3. Kiểm thử cảnh báo và thông báo phục hồi

Chạy **từng lệnh một** ở cửa sổ A. Mỗi kịch bản kéo dài 180 giây. Mở trước Prometheus Alerts, Alertmanager, Slack và Gmail. Lọc theo tên Lab3, làm mới trang khi cần. Sau mỗi lần, đợi trạng thái Inactive và tin Resolved trước khi tiếp tục. Các thông báo là thật.

| Lệnh | Cách hoạt động | Kết quả mong đợi |
|---|---|---|
| `./lab.ps1 error` | Gateway trả HTTP 500 liên tục | Lab3HighErrorRate, 5xx trên 20% |
| `./lab.ps1 slow` | Gateway chờ 2 giây mỗi request | Lab3HighLatency, P95 trên 1 giây |
| `./lab.ps1 down` | Scale order-service về 0, tự đưa về 1 sau 180 giây | Lab3ServiceDown |

Rule cần thỏa điều kiện liên tục 1 phút. Theo dõi Pending trong phút đầu và Firing ở phút thứ hai hoặc ba. Truy vấn HTTP dùng cửa sổ 1 phút nên dữ liệu có thể còn phản ánh lỗi sau khi script dừng. Alertmanager chỉ chuyển alert có nhãn lab=lab3 tới cả hai kênh.

Trong lúc down, lệnh `check` có thể báo thiếu target do Order Service đã dừng. Giữ cửa sổ down mở cho tới khi tự phục hồi. Nếu vẫn chạy normal lúc down, request /orders có thể trả 502 và kích hoạt thêm HighErrorRate. Muốn tách riêng thì đợi normal kết thúc trước down. Nếu đóng cửa sổ giữa chừng, chạy `./lab.ps1 restore`. Sau khi phục hồi chạy lại demo, normal và check.

## 4. Kiểm tra kết quả triển khai

- Dùng `./lab.ps1 status` để kiểm tra node Ready, các Pod trong `monitoring` và `lab3-app`, cùng trạng thái chứng chỉ TLS.
- Trong Prometheus, mở Targets để kiểm tra ba dịch vụ và mở Alerts để kiểm tra [ba luật cảnh báo](monitoring/monitor.yaml).
- Trong Alertmanager, đối chiếu tên cảnh báo và receiver với [cấu hình Slack và email](monitoring/alertmanager.yaml). Xác nhận cả hai kênh nhận được thông báo khi xảy ra sự cố và sau khi phục hồi.

### Truy vấn Prometheus

Chạy từng biểu thức trong Query. Khi normal đang chạy, kiểm tra ba target có giá trị 1, tốc độ request theo service và P95 tính bằng giây. P95 có thể là NaN khi không có request trong cửa sổ đo.

```promql
up{namespace="lab3-app"}

sum by (service, method, status) (http_requests_total{namespace="lab3-app"})

sum by (service) (rate(http_requests_total{namespace="lab3-app"}[1m]))

histogram_quantile(0.95, sum by (le, service) (rate(http_request_duration_seconds_bucket{namespace="lab3-app"}[1m])))
```

Nếu bỏ lỡ Firing, truy vấn sau trả về 1 cho từng cảnh báo đã Firing trong 12 giờ qua. Dùng Graph với `ALERTS{lab="lab3"}` để xem các khoảng Pending và Firing. Dữ liệu chỉ còn khi Prometheus vẫn giữ lịch sử.

```promql
max_over_time(ALERTS{lab="lab3",alertstate="firing"}[12h])
```

### Kiểm tra Grafana

Trong PowerShell tại Lab3, kiểm tra hai ConfigMap và tên file JSON của mỗi ConfigMap.

```powershell
$k = '../.local/lab3-tools/kubectl.exe'
& $k --kubeconfig ../.local/lab3-tools/lab3.yaml --context kind-lab3 -n monitoring get configmap lab3-kubernetes lab3-application -o 'go-template={{range .items}}{{.metadata.name}} {{range $key,$value := .data}}{{$key}}{{end}}{{"\n"}}{{end}}'
```

1. Mở [Kubernetes Overview](https://grafana.lab3.test:8443/d/lab3-namespace). Chọn All rồi lab3-app. Kiểm tra CPU, RAM, tổng số Pod và trạng thái Pod theo namespace. Khi chọn lab3-app, chỉ còn các Pod của ứng dụng trong kết quả.
2. Chạy `./lab.ps1 normal -Seconds 600`, đợi 1–2 phút và mở [Application Monitoring](https://grafana.lab3.test:8443/d/lab3-service). Chọn All rồi api-gateway. Kiểm tra tốc độ request, tỷ lệ 5xx, replica sẵn sàng, mã HTTP, P95 và lưu lượng theo đường dẫn.
3. Chọn khoảng thời gian có lỗi để xem HTTP 500 và P95 tăng. Ba ô thống kê hiển thị số liệu tại cuối khoảng đã chọn. Để xem lịch sử replica, dùng Graph trong Prometheus với `kube_deployment_status_replicas_available{namespace="lab3-app"}`.

Panel Requests by endpoint cần hiển thị các đường dẫn như `/users` và `/orders`. Prometheus lưu đường dẫn Flask ở nhãn `exported_endpoint` vì nhãn `endpoint` đã dùng cho cổng scrape.

## 5. Kiến trúc và luồng dữ liệu

- Một image, ba Deployment theo ROLE. Gateway :5000 gọi User :5001 và Order :5002. Khi tạo đơn, Order gọi User để xác nhận người dùng.
- `app/metrics.py` dùng Counter theo method, endpoint và status cùng Histogram độ trễ. Bỏ qua health check và scrape. Một request bên ngoài có thể sinh nhiều request nội bộ, vì vậy lọc service=api-gateway để đo lưu lượng người dùng.
- `monitoring/monitor.yaml` dùng release=monitoring để Prometheus chọn ServiceMonitor và PrometheusRule. ServiceMonitor chọn Service có monitoring=enabled và port http trong lab3-app, scrape mỗi 15 giây. Khi scale về 0, target có thể biến mất nên rule dùng số replica khả dụng.
- Hai JSON tự xây dựng trong `monitoring/dashboards` được Kustomize đóng gói thành ConfigMap gắn grafana_dashboard=1. Sidecar Grafana tự nạp. Không cần import thủ công.

## 6. Kiểm tra lỗi và dọn dẹp

Chạy các lệnh chẩn đoán trong cửa sổ PowerShell riêng ở Lab3.

```powershell
$env:KUBECONFIG = (Resolve-Path ../.local/lab3-tools/lab3.yaml).Path
$k = '../.local/lab3-tools/kubectl.exe'
& $k get pods -A
& $k get events -A --sort-by=.lastTimestamp
& $k -n kube-system exec ds/cilium -c cilium-agent -- cilium-dbg status
& $k -n monitoring describe certificate lab3-tls
& $k -n monitoring logs statefulset/alertmanager-lab3-alertmanager -c alertmanager --tail=30
```

- Nếu Docker chưa chạy hoặc cổng 8443 bận, xử lý trước khi deploy. Nếu lỗi tải image hoặc chart, kiểm tra mạng rồi chạy lại deploy. Deploy lại sẽ restart ứng dụng, mất dữ liệu mẫu.
- Nếu check thành công nhưng trình duyệt không mở được, kiểm tra hosts và proxy. Nếu dashboard trống, chạy normal, chọn Last 15 minutes, đợi ít nhất hai lần scrape và chọn All.
- Nếu Firing nhưng thiếu thông báo, kiểm tra webhook, App Password, kết nối SMTP 587 và thư rác. Không chia sẻ log chứa URL bí mật. Chạy `./lab.ps1 notify` để nhập lại thông tin, đợi Secret được đồng bộ và thử lại.
### Dọn tài nguyên sau thực hành

Đợi các kịch bản kết thúc. Lệnh sau yêu cầu nhập `lab3` để xác nhận. Xóa cluster sẽ xóa cả lịch sử Prometheus và Secret bên trong cluster.

```powershell
./lab.ps1 remove
& ../.local/lab3-tools/kind.exe get clusters
docker image rm lab3-app:local
```

Nếu không còn cluster nào dùng image node, có thể chạy `docker image rm kindest/node:v1.32.2`. Không cần dọn volume hoặc cache của các dự án khác. Xóa riêng ba hostname lab3.test đã thêm trong hosts nếu không dùng tiếp. Khi thực hành lại, chạy tools.ps1 nếu thiếu công cụ rồi deploy và nhập lại thông tin xác thực.
