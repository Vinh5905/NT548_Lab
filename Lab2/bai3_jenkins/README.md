# Lab 02 Câu 3 — CI/CD microservices Flask trên AWS

Hai service mẫu chạy trên K3s một node tại EC2 Ubuntu 24.04 ở Singapore (`ap-southeast-1`). Jenkins chạy pytest, gửi coverage cho SonarQube, chờ Quality Gate, rồi build và đẩy hai image lên Amazon ECR. K3s kéo image từ ECR và Jenkins kiểm tra rollout của cả hai Deployment.

- User Service tạo và truy vấn user trên cổng `5001`.
- Order Service tạo và truy vấn đơn hàng trên cổng `5002`, rồi gọi User Service để lấy tên và email theo `user_id`.
- Hai service lưu dữ liệu mẫu trong bộ nhớ. Pod mới sau rollout bắt đầu với dữ liệu rỗng.

Mã ứng dụng lấy từ [Flask Microservices API](https://github.com/nikamurkaa/flask-microservices-api). Giữ [giấy phép MIT gốc](LICENSE) khi phân phối mã. Dockerfile, bộ test, Terraform, manifest và pipeline được bổ sung cho bài lab.

## Kiến trúc và trạng thái bài lab

```mermaid
flowchart LR
  A[Git mirror trên EC2] --> B[Jenkins]
  B --> C[pytest và coverage]
  C --> D[SonarQube Quality Gate]
  D -->|Đạt| E[Docker build]
  E --> F[Amazon ECR]
  B -->|Triển khai và kiểm tra rollout| G[K3s]
  F -->|K3s kéo image| G
  G --> H[Order Service]
  H --> I[User Service]
```

Build #5 trên EC2 hoàn thành 7 stage trong khoảng 100 giây. Cả 4 test đều đạt, coverage toàn dự án là 79,4%. Quality Gate kiểm tra một điều kiện và ghi nhận 0 vi phạm mới. Sau khi thu minh chứng, nhóm đã xóa EC2, đĩa gốc và các image trên ECR. Hai kho ECR được giữ trống. Tag `ci-5` bên dưới là ví dụ từ lần chạy này.

Khi dựng lại trên cùng tài khoản, dùng đúng state local cũ và kiểm tra các tài nguyên còn tồn tại trong plan. Không áp dụng lại plan cũ. Nếu thiếu state mà mạng hoặc IAM role cũ vẫn tồn tại, hãy đối chiếu và nhập tài nguyên vào state trước khi tạo mới. Dùng lại các kho ECR có sẵn bằng cách bỏ qua vòng lặp tạo kho ở mục 2 và giữ phần khai báo biến. Tạo lại Jenkins Credentials, token SonarQube và mật khẩu mới trên máy mới. Chỉ cho phép mã nguồn đã duyệt chạy trong job vì Jenkins có quyền dùng Docker trên EC2.

## 1. Tạo EC2 và kết nối Session Manager

Cài Git, Terraform từ `1.10`, AWS CLI v2 có `aws login` và Session Manager plugin trên máy quản trị. Dùng một AWS profile có quyền triển khai [stack Terraform của Câu 3](infra/versions.tf). Stack tạo EC2 Ubuntu x86_64, instance profile `lab02-3-ec2-ssm` và mạng của EC2. Security Group chỉ có outbound TCP 80/443. [AWS CLI login](https://docs.aws.amazon.com/cli/latest/userguide/cli-configure-sign-in.html) · [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html)

Chạy từng lệnh dưới đây trong PowerShell ở gốc repo. Đối chiếu danh tính STS và xem plan trước khi apply. Khi tiếp tục trên EC2 đã dựng, dùng state đã lưu để lấy `instanceId`.

```powershell
$env:AWS_PROFILE = 'nt548-personal'
aws login --profile $env:AWS_PROFILE --region ap-southeast-1
aws sts get-caller-identity --profile $env:AWS_PROFILE
New-Item -ItemType Directory -Force '.local/Lab02/terraform-bai3' | Out-Null

Push-Location 'Lab2/bai3_jenkins/infra'
terraform init
terraform validate
terraform plan -out=../../../.local/Lab02/terraform-bai3/cau3.tfplan
terraform apply ../../../.local/Lab02/terraform-bai3/cau3.tfplan
$instanceId = terraform output -raw instance_id
Pop-Location

aws ssm start-session --target $instanceId --region ap-southeast-1 --profile $env:AWS_PROFILE
```

## 2. Tạo ECR và cấp quyền cho EC2

Từ PowerShell ở gốc repo, dùng profile quản trị có quyền tạo ECR repository và gắn IAM inline policy. Thay `aws-admin-profile` bằng profile của tài khoản đang chạy lab. Hai repository dùng tag bất biến và AES256. Nếu repository đã có sẵn, xác minh cấu hình bằng `aws ecr describe-repositories` rồi dùng lại.

```powershell
$admin = 'aws-admin-profile'
$region = 'ap-southeast-1'
$account = aws sts get-caller-identity --profile $admin --query Account --output text
if ($LASTEXITCODE -ne 0 -or $account -notmatch '^[0-9]{12}$') { throw 'AWS account is unavailable' }

$repositories = @('nt548/lab02-3-user', 'nt548/lab02-3-order')
foreach ($repository in $repositories) {
    aws ecr create-repository --profile $admin --region $region `
        --repository-name $repository --image-tag-mutability IMMUTABLE `
        --encryption-configuration encryptionType=AES256 `
        --tags Key=Project,Value=NT548-Lab02-Cau3
    if ($LASTEXITCODE -ne 0) { throw "Could not create repository $repository" }
}

$arns = @($repositories | ForEach-Object { "arn:aws:ecr:${region}:${account}:repository/$_" })
$policy = @{
    Version = '2012-10-17'
    Statement = @(
        @{
            Effect = 'Allow'
            Action = 'ecr:GetAuthorizationToken'
            Resource = '*'
            Condition = @{ StringEquals = @{ 'aws:RequestedRegion' = $region } }
        },
        @{
            Effect = 'Allow'
            Action = @(
                'ecr:BatchCheckLayerAvailability', 'ecr:BatchGetImage',
                'ecr:GetDownloadUrlForLayer', 'ecr:InitiateLayerUpload',
                'ecr:UploadLayerPart', 'ecr:CompleteLayerUpload', 'ecr:PutImage',
                'ecr:DescribeImages', 'ecr:DescribeRepositories'
            )
            Resource = $arns
        }
    )
}
$policyFile = Join-Path (Resolve-Path '.local/Lab02').Path 'ecr-instance-role.json'
$policy | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $policyFile -Encoding ascii
aws iam put-role-policy --profile $admin --role-name lab02-3-ec2-ssm `
    --policy-name NT548-Lab02-Cau3-ECR-PushPull --policy-document "file://$policyFile"
```

Jenkins và kubelet dùng thông tin xác thực tạm thời của instance role. Jenkins gọi `aws ecr get-login-password` khi push và xóa cấu hình Docker tạm sau stage. Kubelet tự lấy token khi cần pull. [Xác thực registry ECR](https://docs.aws.amazon.com/AmazonECR/latest/userguide/registry_auth.html)

## 3. Cài Docker, AWS CLI và K3s trên EC2

Các khối Bash chạy trong phiên Session Manager trên EC2. Cài Docker Engine và Docker Compose plugin từ kho APT chính thức dành cho Ubuntu 24.04. [Cài Docker Engine trên Ubuntu](https://docs.docker.com/engine/install/ubuntu/)

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl unzip git python3 python3-venv \
  openjdk-21-jre-headless fontconfig
sudo systemctl enable --now docker
sudo docker run --rm hello-world

aws_installer=$(mktemp)
curl -fsSL https://awscli.amazonaws.com/v2/install.sh -o "$aws_installer"
sudo bash "$aws_installer" --system
rm -f -- "$aws_installer"
aws sts get-caller-identity --region ap-southeast-1
```

Kết quả STS trên EC2 phải là session của role `lab02-3-ec2-ssm` trong tài khoản đang dùng. Cài K3s một node với phiên bản đã kiểm chứng. Đợi `get nodes` hiển thị `Ready` trước bước kế tiếp. [Cài K3s](https://docs.k3s.io/quick-start)

```bash
k3s_installer=$(mktemp)
curl -fsSL https://get.k3s.io -o "$k3s_installer"
sudo env INSTALL_K3S_VERSION='v1.37.3+k3s1' \
  sh "$k3s_installer" server --disable=traefik --disable=servicelb
rm -f -- "$k3s_installer"
sudo k3s kubectl get nodes
sudo k3s kubectl create namespace lab02-3 --dry-run=client -o yaml |
  sudo k3s kubectl apply -f -
```

Cài credential provider của cùng nhánh Kubernetes, kiểm tra SHA-256 và giới hạn hai URI ECR mà kubelet chuyển cho provider. [Cấu hình kubelet credential provider](https://kubernetes.io/docs/tasks/administer-cluster/kubelet-credential-provider/)

```bash
(
  set -euo pipefail
  region=ap-southeast-1
  account=$(aws sts get-caller-identity --region "$region" --query Account --output text)
  [[ "$account" =~ ^[0-9]{12}$ ]]
  registry="$account.dkr.ecr.$region.amazonaws.com"
  base=/var/lib/rancher/credentialprovider
  url=https://storage.googleapis.com/k8s-artifacts-prod/binaries/cloud-provider-aws/v1.37.0/linux/amd64/ecr-credential-provider-linux-amd64
  tmp=$(mktemp -d)
  trap 'rm -f -- "$tmp/provider" "$tmp/checksum"; rmdir -- "$tmp"' EXIT
  curl -fsSL "$url" -o "$tmp/provider"
  curl -fsSL "$url.sha256" -o "$tmp/checksum"
  printf '%s  %s\n' "$(awk 'NR==1 {print $1}' "$tmp/checksum")" "$tmp/provider" | sha256sum -c -
  sudo install -d -m 0755 "$base/bin" /etc/rancher/k3s/config.yaml.d
  sudo install -m 0755 "$tmp/provider" "$base/bin/ecr-credential-provider"
  sudo tee "$base/config.yaml" >/dev/null <<EOF
apiVersion: kubelet.config.k8s.io/v1
kind: CredentialProviderConfig
providers:
  - name: ecr-credential-provider
    matchImages:
      - "$registry/nt548/lab02-3-user"
      - "$registry/nt548/lab02-3-order"
    defaultCacheDuration: "8h"
    apiVersion: credentialprovider.kubelet.k8s.io/v1
    env:
      - name: AWS_REGION
        value: "$region"
EOF
  sudo tee /etc/rancher/k3s/config.yaml.d/30-ecr-credential-provider.yaml >/dev/null <<EOF
image-credential-provider-config: $base/config.yaml
image-credential-provider-bin-dir: $base/bin
EOF
  sudo systemctl restart k3s
  sudo k3s kubectl wait --for=condition=Ready "node/$(hostname)" --timeout=180s
)
```

## 4. Cài Jenkins và SonarQube

Tạo cấu hình systemd trước khi cài Jenkins để giao diện lắng nghe tại `127.0.0.1:8080` ngay khi khởi động. Phương án đã kiểm chứng dùng Java 21 và Jenkins LTS `2.580.3`. [Cài Jenkins trên Ubuntu](https://www.jenkins.io/doc/book/installing/linux/) · [Quản lý Jenkins bằng systemd](https://www.jenkins.io/doc/book/system-administration/systemd-services/)

```bash
sudo install -d -m 0755 /etc/systemd/system/jenkins.service.d /etc/apt/keyrings
sudo tee /etc/systemd/system/jenkins.service.d/10-nt548.conf >/dev/null <<'EOF'
[Service]
Environment="JENKINS_LISTEN_ADDRESS=127.0.0.1"
Environment="JENKINS_PORT=8080"
Environment="KUBECONFIG=/var/lib/jenkins/.kube/config"
Environment="JAVA_OPTS=-Djava.awt.headless=true -Xms128m -Xmx1536m"
EOF
sudo curl -fsSL https://pkg.jenkins.io/debian-stable/jenkins.io-2026.key \
  -o /etc/apt/keyrings/jenkins-keyring.asc
printf '%s\n' 'deb [signed-by=/etc/apt/keyrings/jenkins-keyring.asc] https://pkg.jenkins.io/debian-stable binary/' |
  sudo tee /etc/apt/sources.list.d/jenkins.list >/dev/null
sudo apt-get update
sudo apt-get install -y jenkins
sudo usermod -aG docker jenkins
sudo systemctl daemon-reload
sudo systemctl enable jenkins
sudo systemctl restart jenkins
sudo -u jenkins -H docker version --format '{{.Server.Version}}'
```

Kiểm tra `vm.max_map_count` tối thiểu `524288` và `fs.file-max` tối thiểu `131072`. Nếu thấp hơn, ghi giá trị tối thiểu tương ứng vào `/etc/sysctl.d/90-nt548-sonarqube.conf` rồi chạy `sudo sysctl --system`. Cấu hình sau dùng Docker Compose với PostgreSQL 17 và lưu dữ liệu trên volume. Mật khẩu PostgreSQL được sinh trên EC2 và lưu tại `.env` có quyền `0600`. [Yêu cầu Linux của SonarQube](https://docs.sonarsource.com/sonarqube-community-build/server-installation/pre-installation/linux) · [Cài SonarQube từ Docker](https://docs.sonarsource.com/sonarqube-community-build/server-installation/from-docker-image/installation-overview)

```bash
sysctl vm.max_map_count fs.file-max
install -d -m 0700 "$HOME/nt548-sonarqube"
cd "$HOME/nt548-sonarqube"
umask 077
test -s .env || printf 'SONAR_DB_PASSWORD=%s\n' "$(openssl rand -hex 32)" > .env
cat > compose.yaml <<'EOF'
services:
  db:
    image: postgres:17-alpine
    restart: unless-stopped
    mem_limit: 768m
    environment:
      POSTGRES_DB: sonar
      POSTGRES_USER: sonar
      POSTGRES_PASSWORD: ${SONAR_DB_PASSWORD:?database password required}
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U sonar -d sonar"]
      interval: 5s
      timeout: 3s
      retries: 30
    volumes:
      - db_data:/var/lib/postgresql/data
  sonar:
    image: sonarqube:community
    container_name: lab02-3-sonarqube
    restart: unless-stopped
    mem_limit: 3g
    depends_on:
      db:
        condition: service_healthy
    environment:
      SONAR_JDBC_URL: jdbc:postgresql://db:5432/sonar
      SONAR_JDBC_USERNAME: sonar
      SONAR_JDBC_PASSWORD: ${SONAR_DB_PASSWORD:?database password required}
    ports: ['127.0.0.1:9000:9000']
    ulimits:
      nofile: {soft: 131072, hard: 131072}
      nproc: 8192
    volumes:
      - sonar_data:/opt/sonarqube/data
      - sonar_extensions:/opt/sonarqube/extensions
      - sonar_logs:/opt/sonarqube/logs
networks:
  default:
    name: lab02-3-sonar
volumes:
  db_data:
  sonar_data:
  sonar_extensions:
  sonar_logs:
EOF
sudo docker compose up -d
sudo docker compose ps
curl -fsS http://127.0.0.1:9000/api/system/status
```

Đợi SonarQube trả `"status":"UP"`. Mở hai tunnel từ hai cửa sổ PowerShell khác nhau. Điền ID EC2 của bạn vào biến `$instanceId` trong mỗi cửa sổ.

```powershell
aws ssm start-session --profile nt548-personal --region ap-southeast-1 `
    --target $instanceId --document-name AWS-StartPortForwardingSession `
    --parameters 'portNumber=8080,localPortNumber=18080'
```

```powershell
aws ssm start-session --profile nt548-personal --region ap-southeast-1 `
    --target $instanceId --document-name AWS-StartPortForwardingSession `
    --parameters 'portNumber=9000,localPortNumber=19000'
```

- **Jenkins** mở `http://127.0.0.1:18080`. Với bản cài mới, đọc mật khẩu khởi tạo tại `/var/lib/jenkins/secrets/initialAdminPassword` trong Session Manager và hoàn tất Setup Wizard. Cài các plugin Pipeline, Git, JUnit, Credentials Binding, Plain Credentials và Pipeline Stage View.
- **SonarQube** mở `http://127.0.0.1:19000` và đổi mật khẩu quản trị mặc định. Tạo project private với key `lab02-3-flask`. Trong **My Account → Security**, tạo **Project Analysis Token** cho project này. Thêm token vào Jenkins Credentials dưới dạng **Secret text** với ID `lab02-3-sonar-token`.

## 5. Cấp quyền triển khai cho Jenkins

Role dưới đây cho phép Jenkins cập nhật Deployment và Service trong `lab02-3`, đồng thời đọc Pod để xác minh rollout. Kubeconfig dùng chứng chỉ CA của cluster và gọi một helper để nhận token ngắn hạn cho ServiceAccount.

```bash
sudo k3s kubectl apply -f - <<'EOF'
apiVersion: v1
kind: ServiceAccount
metadata: {name: jenkins-deployer, namespace: lab02-3}
---
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata: {name: jenkins-deployer, namespace: lab02-3}
rules:
  - apiGroups: ["apps"]
    resources: ["deployments"]
    verbs: ["get", "list", "watch", "create", "patch"]
  - apiGroups: [""]
    resources: ["services"]
    verbs: ["get", "list", "watch", "create", "patch"]
  - apiGroups: [""]
    resources: ["pods"]
    verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata: {name: jenkins-deployer, namespace: lab02-3}
subjects: [{kind: ServiceAccount, name: jenkins-deployer, namespace: lab02-3}]
roleRef: {apiGroup: rbac.authorization.k8s.io, kind: Role, name: jenkins-deployer}
EOF

sudo tee /usr/local/sbin/nt548-k3s-token >/dev/null <<'EOF'
#!/bin/bash
set -euo pipefail
[[ $# -eq 0 ]]
token=$(/usr/local/bin/k3s kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml \
  -n lab02-3 create token jenkins-deployer --duration=10m)
printf '{"apiVersion":"client.authentication.k8s.io/v1beta1","kind":"ExecCredential","status":{"token":"%s"}}\n' "$token"
EOF
sudo chown root:root /usr/local/sbin/nt548-k3s-token
sudo chmod 0755 /usr/local/sbin/nt548-k3s-token
printf '%s\n' 'jenkins ALL=(root) NOPASSWD: /usr/local/sbin/nt548-k3s-token ""' |
  sudo tee /etc/sudoers.d/nt548-jenkins-k3s >/dev/null
sudo chmod 0440 /etc/sudoers.d/nt548-jenkins-k3s
sudo visudo -cf /etc/sudoers.d/nt548-jenkins-k3s

sudo install -d -m 0755 /etc/nt548-jenkins
sudo install -m 0644 /var/lib/rancher/k3s/server/tls/server-ca.crt /etc/nt548-jenkins/k3s-ca.crt
sudo install -d -m 0700 -o jenkins -g jenkins /var/lib/jenkins/.kube
sudo -u jenkins -H tee /var/lib/jenkins/.kube/config >/dev/null <<'EOF'
apiVersion: v1
kind: Config
clusters:
  - name: nt548-k3s
    cluster: {server: "https://127.0.0.1:6443", certificate-authority: /etc/nt548-jenkins/k3s-ca.crt}
contexts:
  - name: nt548-k3s
    context: {cluster: nt548-k3s, namespace: lab02-3, user: jenkins-deployer}
current-context: nt548-k3s
users:
  - name: jenkins-deployer
    user:
      exec:
        apiVersion: client.authentication.k8s.io/v1beta1
        command: /usr/bin/sudo
        args: ["-n", "/usr/local/sbin/nt548-k3s-token"]
        interactiveMode: Never
EOF
sudo chmod 0600 /var/lib/jenkins/.kube/config
sudo -u jenkins -H env KUBECONFIG=/var/lib/jenkins/.kube/config \
  kubectl auth can-i patch deployments -n lab02-3
```

Kết quả kiểm tra quyền phải là `yes`. Kubelet xác thực ECR riêng bằng instance role của EC2.

## 6. Đưa mã nguồn lên EC2 và tạo job

Jenkinsfile dùng thư mục Câu 3 làm gốc workspace. Trên EC2, clone repo Git có revision cần chạy rồi xuất riêng Câu 3 từ gốc bản clone. Nếu commit đang ở Windows, chạy lệnh `git archive` ở đó, đóng gói các đường dẫn được liệt kê bên dưới và chuyển file bằng kênh quản trị đã được cấp quyền. Với môi trường chỉ có Session Manager, khối PowerShell tiếp theo tạo đoạn Bash để dán vào phiên Ubuntu.

```bash
git archive --format=tar.gz -o "$HOME/lab02-3-source.tar.gz" HEAD:Lab2/bai3_jenkins -- \
  Jenkinsfile Dockerfile.user Dockerfile.order LICENSE .dockerignore .coveragerc \
  requirements-test.txt sonar-project.properties services tests k8s k8s-aws
```

```powershell
$archive = Join-Path (Resolve-Path '.local/Lab02').Path 'cau3-source.tar.gz'
git archive --format=tar.gz -o $archive 'HEAD:Lab2/bai3_jenkins' -- `
    Jenkinsfile Dockerfile.user Dockerfile.order LICENSE .dockerignore .coveragerc `
    requirements-test.txt sonar-project.properties services tests k8s k8s-aws
if ($LASTEXITCODE -ne 0) { throw 'Source archive failed' }
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLower()
$encoded = [Convert]::ToBase64String([IO.File]::ReadAllBytes($archive))
$wrapped = ([regex]::Matches($encoded, '.{1,64}') | ForEach-Object Value) -join "`n"
$snippet = @'
base64 -d > "$HOME/lab02-3-source.tar.gz" <<'LAB_SOURCE'
__SOURCE__
LAB_SOURCE
printf '%s  %s\n' '__SHA256__' "$HOME/lab02-3-source.tar.gz" | sha256sum -c -
'@
$snippet.Replace('__SOURCE__', $wrapped).Replace('__SHA256__', $hash) | Set-Clipboard
```

Trên EC2 mới, tạo Git mirror chỉ đọc qua loopback. Giữ thư mục nguồn được tạo ở bước này để lần cập nhật tiếp theo có thể commit tiếp trên cùng lịch sử Git. Nếu dùng lại mirror đã có trên EC2, trước khi giải nén gói mới hãy clone từ mirror đó vào thư mục nguồn mới để các commit nối tiếp nhau.

```bash
(
  set -euo pipefail
  source_dir="$HOME/nt548-flask-source"
  mirror=/srv/nt548-source/nt548-lab02-3.git
  mkdir -p "$source_dir"
  tar -xzf "$HOME/lab02-3-source.tar.gz" -C "$source_dir"
  git -C "$source_dir" init --initial-branch=main
  git -C "$source_dir" add -A
  if ! git -C "$source_dir" diff --cached --quiet; then
    git -C "$source_dir" -c user.name='NT548 Lab' -c user.email='lab@example.com' \
      commit -m 'Update Lab 02 exercise 3 source'
  fi

  id -u nt548-git >/dev/null 2>&1 ||
    sudo useradd --system --no-create-home --shell /usr/sbin/nologin nt548-git
  sudo install -d -o nt548-git -g nt548-git -m 0755 "$mirror"
  sudo -u nt548-git git init --bare --initial-branch=main "$mirror"
  bundle=$(mktemp)
  delivery=$(sudo mktemp)
  trap 'rm -f -- "$bundle"; sudo rm -f -- "$delivery"' EXIT
  git -C "$source_dir" bundle create "$bundle" main
  sudo install -o nt548-git -g nt548-git -m 0600 "$bundle" "$delivery"
  sudo -u nt548-git git --git-dir="$mirror" fetch "$delivery" main:refs/heads/main
)
sudo tee /etc/systemd/system/nt548-lab-git.service >/dev/null <<'EOF'
[Unit]
Description=Read-only Git source for Lab 02 exercise 3
After=network.target

[Service]
User=nt548-git
ExecStart=/usr/bin/git daemon --reuseaddr --listen=127.0.0.1 --port=9418 --base-path=/srv/nt548-source --strict-paths --export-all --disable=receive-pack /srv/nt548-source/nt548-lab02-3.git
Restart=on-failure
NoNewPrivileges=yes

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now nt548-lab-git
git ls-remote git://127.0.0.1:9418/nt548-lab02-3.git refs/heads/main
```

Trong Jenkins, chọn **New Item**, đặt tên `lab02-3-flask`, chọn loại **Pipeline** và lưu cấu hình sau. [Jenkinsfile và Pipeline script from SCM](https://www.jenkins.io/doc/book/pipeline/jenkinsfile/)

| Trường | Giá trị |
|---|---|
| Definition | Pipeline script from SCM |
| SCM | Git |
| Repository URL | `git://127.0.0.1:9418/nt548-lab02-3.git` |
| Branch Specifier | `*/main` |
| Script Path | `Jenkinsfile` |

Chọn **Build Now** và mở **Console Output**. Pipeline chạy checkout, pytest, SonarQube Quality Gate, Docker build, push ECR, apply Kustomize và verify rollout. Jenkins sinh `.k8s-ci` trong workspace từ hai manifest ở `k8s/` và đặt URI ECR có tag `ci-<BUILD_NUMBER>`. Khi dùng lại hai repository ECR có sẵn, giữ job và lịch sử build hiện có. Nếu tạo job mới, dùng **Manage Jenkins → Script Console** để đặt số build tiếp theo lớn hơn số lớn nhất trong các tag `ci-*` hiện có. Ví dụ, chạy `jenkins.model.Jenkins.get().getItemByFullName('lab02-3-flask').updateNextBuildNumber(6)` khi `ci-5` là tag lớn nhất. [Mã pipeline](Jenkinsfile) · [Tham số Quality Gate](https://docs.sonarsource.com/sonarqube-community-build/analyzing-source-code/analysis-parameters/parameters-not-settable-in-ui)

## 7. Chạy mã nguồn và kiểm tra triển khai

Để kiểm tra hai service trực tiếp bằng Docker, chạy từ thư mục nguồn Câu 3 trên EC2. Dùng mạng bridge `lab02-3-demo` cho DNS nội bộ và publish hai cổng qua loopback.

```bash
cd "$HOME/nt548-flask-source"
sudo docker build -f Dockerfile.user -t lab02_3-user-service:demo .
sudo docker build -f Dockerfile.order -t lab02_3-order-service:demo .
sudo docker network create lab02-3-demo
sudo docker run -d --name lab02-3-demo-user --network lab02-3-demo \
  --network-alias user-service -p 127.0.0.1:15501:5001 lab02_3-user-service:demo
sudo docker run -d --name lab02-3-demo-order --network lab02-3-demo \
  -e USER_SERVICE_URL=http://user-service:5001 \
  -p 127.0.0.1:15502:5002 lab02_3-order-service:demo
curl -i http://127.0.0.1:15501/health
curl -i http://127.0.0.1:15502/ready
```

Sau khi Jenkins chạy thành công, xác nhận hai image trên ECR, hai Deployment sẵn sàng và hai Pod đã dùng image của build vừa chạy. Thay `ci-5` bằng tag cần kiểm tra. Kiểm tra sự kiện `Pulled` ngay sau rollout vì Kubernetes lưu sự kiện trong thời gian giới hạn.

```bash
tag=ci-5
for repo in nt548/lab02-3-user nt548/lab02-3-order; do
  aws ecr describe-images --region ap-southeast-1 --repository-name "$repo" \
    --image-ids "imageTag=$tag" --query 'imageDetails[0].{Tags:imageTags,Digest:imageDigest}'
done
sudo k3s kubectl -n lab02-3 get deployments,pods,services
sudo k3s kubectl -n lab02-3 get events --field-selector reason=Pulled
```

Mở hai phiên Session Manager để giữ hai lệnh port-forward. Chạy cặp lệnh `curl` và yêu cầu POST từ phiên EC2 thứ ba.

```bash
sudo k3s kubectl -n lab02-3 port-forward --address 127.0.0.1 svc/lab02-3-user 15001:5001
```

```bash
sudo k3s kubectl -n lab02-3 port-forward --address 127.0.0.1 svc/lab02-3-order 15002:5002
```

```bash
curl -i http://127.0.0.1:15001/health
curl -i http://127.0.0.1:15002/ready

user=$(curl -fsS -H 'Content-Type: application/json' \
  -d '{"name":"Lab Demo","email":"demo@example.com"}' http://127.0.0.1:15001/users)
printf '%s\n' "$user"
user_id=$(printf '%s' "$user" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')
curl -i -H 'Content-Type: application/json' \
  -d "$(printf '{"user_id":%s,"item":"Notebook","price":125.5}' "$user_id")" \
  http://127.0.0.1:15002/orders
```

Hai GET trả `200 OK`. `/ready` chứa `"user-service":"reachable"`. POST đơn hàng trả `201 Created` với `user_id`, tên và email của user vừa tạo. Build #5 đã báo `SUCCESS`, Quality Gate `PASSED` và kubelet ghi nhận kéo cả hai image `ci-5` từ ECR.

Khi nghỉ, có thể dừng EC2 qua Console hoặc `aws ec2 stop-instances --instance-ids <instance-id> --region ap-southeast-1 --profile nt548-personal`. EBS và image ECR vẫn được lưu, nên chi phí lưu trữ có thể tiếp tục. [Dừng và bật lại EC2](https://docs.aws.amazon.com/AWSEC2/latest/UserGuide/Stop_Start.html) · [Giá Amazon ECR](https://aws.amazon.com/ecr/pricing/)

## 8. Dọn tài nguyên sau khi hoàn thành

1. Lưu log, ảnh và kết quả test cần nộp. Dừng job đang chạy và đóng các phiên port-forward. Kiểm tra đúng tài khoản bằng `aws sts get-caller-identity` với từng profile và xác nhận vùng Singapore.
2. Nếu chỉ tạm nghỉ, dừng EC2. Đĩa EBS và image ECR vẫn được lưu. Nếu kết thúc lab, kiểm tra tag và digest trong từng kho ở mục 2 bằng `aws ecr describe-images`. Trong ECR Console, xóa các image thuộc lab, kể cả manifest không gắn tag còn lại của các build đó. Kiểm tra lại bằng `aws ecr list-images` cho từng kho. Không xóa image của nhóm khác.
3. Nếu muốn gỡ toàn bộ stack, kiểm tra inline policy `NT548-Lab02-Cau3-ECR-PushPull` trên role `lab02-3-ec2-ssm`. Policy được tạo ngoài Terraform ở mục 2. Chỉ gỡ policy này khi role không còn được sử dụng và đã xác nhận đúng tài khoản.
4. Từ gốc repo, dùng profile có quyền gỡ stack. Kiểm tra danh sách tài nguyên trước khi xác nhận. Việc hủy EC2 sẽ xóa cả đĩa gốc chứa dữ liệu Jenkins, SonarQube và K3s.

```powershell
Push-Location 'Lab2/bai3_jenkins/infra'
terraform init
terraform state list
terraform plan -destroy
# Chỉ chạy sau khi đã duyệt phạm vi xóa
terraform destroy
Pop-Location
```

5. Kiểm tra lại EC2, EBS, snapshot, Elastic IP và ECR tại Singapore. Giữ state trong thư mục local được Git bỏ qua. Không đưa file state, plan, token, mật khẩu hay kubeconfig vào repo.
