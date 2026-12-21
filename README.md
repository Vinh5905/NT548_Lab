# NT548_Lab

## Lab 2 — Bài 3 · CI/CD với Jenkins trên AWS

[Hướng dẫn triển khai và kiểm tra](Lab2/bai3_jenkins/README.md) · [Jenkinsfile](Lab2/bai3_jenkins/Jenkinsfile)

Jenkins chạy kiểm thử và phân tích mã với SonarQube, đẩy image của User Service và Order Service lên Amazon ECR rồi triển khai lên K3s trên EC2.

## Lab 3 — Giám sát microservices trên Kubernetes

[Hướng dẫn triển khai](Lab3/README.md) · [Cấu hình Helm](Lab3/cluster/values.yaml) · [ServiceMonitor và cảnh báo](Lab3/monitoring/monitor.yaml)

Lab 3 dùng lại hai service của Lab 2 và bổ sung API Gateway. Prometheus thu thập metrics của cả ba service. Grafana hiển thị hai dashboard, Alertmanager chuyển cảnh báo đến Slack và email.
