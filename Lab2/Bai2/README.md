# Lab 2 – Bài 2 · CloudFormation và CodePipeline

CodeCommit `nt548-bai2-cfn` (main) → CodeBuild `nt548-bai2-cfn-build` → CloudFormation `nt548-bai2-infra`. EventBridge kích hoạt pipeline `nt548-bai2-cfn-pipeline` khi có commit mới.

## Các quyền đã dùng

Thư mục [iam](iam/) lưu các tài liệu IAM lấy từ lịch sử CloudTrail trước khi dọn lab. [roles.json](iam/roles.json) ghi tên, đường dẫn và policy gắn với từng role. Tên role CodePipeline kết thúc bằng `pipeli` đúng như AWS đã tạo. Mỗi thư mục có một `trust.json` cho phép dịch vụ tương ứng nhận role.

| Dịch vụ | Phần thiết lập thủ công | Policy do Console tạo |
|---|---|---|
| [CodeBuild](iam/codebuild/) | [Build, S3, Taskcat, SSM và EC2](iam/codebuild/nt548-bai2-build-permissions.json) | Base và CloudWatch Logs |
| [CodePipeline](iam/codepipeline/) | [Deploy stack cha và chuyển role](iam/codepipeline/nt548-bai2-pipeline-deploy-permissions.json) | S3 artifact, CodeCommit và CodeBuild |
| [CloudFormation](iam/cloudformation/) | [Tạo hạ tầng](iam/cloudformation/nt548-bai2-cloudformation-deploy-permissions.json) và [chuyển role cho nested stack](iam/cloudformation/nt548-bai2-nested-stack-pass-role.json) | Không có |
| [EventBridge](iam/eventbridge/) | Console tạo rule cho nhánh main | StartPipelineExecution |

## Dựng lại bằng Console

1. Dùng tài khoản `947856326077`, region Singapore. Tạo lại repo CodeCommit và đẩy mã nguồn từ gốc repo để giữ đường dẫn `Lab2/Bai2`. Kiểm tra bucket trong [buildspec.yml](buildspec.yml) và tạo lại hai tham số SSM `/nt548/lab2/ssh-cidr` (IPv4/32) và `/nt548/lab2/ssh-public-key` (khóa công khai OpenSSH).
2. Tạo CodeBuild với Python 3.12 và đường dẫn buildspec `Lab2/Bai2/buildspec.yml`. Cho Console tạo role. Vào IAM → Roles → role CodeBuild → Add permissions → Create inline policy → JSON. Dán file Build trong bảng, đặt tên theo tên file bỏ đuôi .json.
3. Tạo CodePipeline với nguồn CodeCommit, nhánh main, EventBridge và CodePipeline default. Chọn project CodeBuild ở trên. Cho Console tạo role và các managed policy theo bucket artifact mới. Bỏ qua Test vì buildspec đã chạy cfn-lint và Taskcat. Tạm bỏ qua Deploy.
4. Vào IAM → Roles → Create role → AWS service → CloudFormation. Đặt tên `nt548-bai2-cloudformation-deploy-role`. Thêm hai inline policy ở dòng CloudFormation, sau đó thêm inline policy ở dòng CodePipeline cho role pipeline. Nếu tên role hoặc tài khoản thay đổi, cập nhật các ARN trước khi lưu.
5. Edit pipeline → Add stage → Deploy → AWS CloudFormation → Create or update a stack. Chọn role CloudFormation, stack `nt548-bai2-infra`, đường dẫn `BuildArtifact::packaged-template.yaml` nếu output của Build tên BuildArtifact. Trong Advanced → Parameter overrides, điền JSON gồm `AmiId`, `SshCidr`, `SshPublicKey` với giá trị thực lấy từ ba đường dẫn trong [.taskcat.yaml](.taskcat.yaml). Taskcat chỉ tự đọc SSM khi kiểm thử.
6. Release change, kiểm tra Outputs của stack cha. Sau khi demo, tắt rule EventBridge và xóa stack cha trước khi xóa các role. NAT Gateway và EC2 có thể phát sinh phí.

## Tạo template IAM để xem hoặc dùng lại

Nếu muốn quản lý IAM bằng CloudFormation, dùng cách này thay cho việc để Console tạo các role trùng tên. Từ thư mục gốc repo chạy hai lệnh sau để xuất và kiểm tra template cục bộ.

```bash
python3 Lab2/Bai2/iam/render.py > /tmp/nt548-bai2-iam.json
cfn-lint -r ap-southeast-1 -- /tmp/nt548-bai2-iam.json
```

Template chỉ tạo IAM. Khi triển khai riêng bằng CloudFormation, chọn stack `nt548-bai2-iam`, nhập tên bucket artifact mới vào `ArtifactBucket`, xác nhận CAPABILITY_NAMED_IAM rồi chọn các role có sẵn khi tạo dịch vụ. Chọn đúng bucket đó trong phần Artifact store của pipeline. JSON gốc vẫn giữ tên bucket cũ để đối chiếu. Các ARN khác vẫn theo tài khoản, tên tài nguyên và region của lab. Rà soát quyền EC2 trên toàn region và quyền S3 trước khi tái sử dụng ở môi trường khác.
