# Bí mật của ứng dụng nằm trong AWS Secrets Manager, không nằm trong file trên máy người deploy.
#
# Luồng: Terraform tạo secret (JSON) -> External Secrets Operator trong cluster đọc nó bằng IRSA
# -> tạo/cập nhật Secret Kubernetes `app-secrets` mà Helm chart dùng (envFrom).
# scripts/deploy-eks.sh cài operator và khai báo SecretStore/ExternalSecret.
#
# Được gì so với file .env.k8s.eks trước đây:
#   - Không còn bản rõ của bí mật trên máy ai; ai cần thì đọc qua IAM và có log CloudTrail.
#   - Secret được mã hoá bằng KMS (khoá aws/secretsmanager do AWS quản lý, không tốn thêm phí).
#   - Đổi giá trị trong Secrets Manager thì operator tự đồng bộ lại `app-secrets` (refreshInterval);
#     pod đọc biến môi trường lúc khởi động nên cần `kubectl rollout restart` sau khi đổi.
#   - Pod ứng dụng không có quyền AWS nào; chỉ operator đọc được đúng một secret này.
#
# Lưu ý: giá trị sinh ra vẫn có trong Terraform state (bucket S3 đã mã hoá, chặn public),
# giống mật khẩu RDS vốn đã nằm trong state.

resource "random_password" "app_secret_key" {
  length  = 64
  special = false
}

resource "random_password" "jwt_secret_key" {
  length  = 64
  special = false
}

# Không dùng ký tự đặc biệt để dán vào form đăng nhập hay biến môi trường không phải escape
resource "random_password" "admin_password" {
  length  = 24
  special = false
}

resource "aws_secretsmanager_secret" "app" {
  name        = "${var.project_name}/app"
  description = "Bi mat cua ung dung (DB, khoa JWT, tai khoan admin), dong bo vao Secret app-secrets"

  # Xoá ngay khi destroy thay vì chờ 7-30 ngày: lần apply sau tạo lại được secret cùng tên.
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id = aws_secretsmanager_secret.app.id
  # Khoá trong JSON trở thành khoá trong Secret Kubernetes, phải khớp với biến môi trường mà backend đọc
  secret_string = jsonencode({
    DB_USER        = var.db_username
    DB_PASSWORD    = var.db_password
    SECRET_KEY     = random_password.app_secret_key.result
    JWT_SECRET_KEY = random_password.jwt_secret_key.result
    ADMIN_USERNAME = "admin"
    ADMIN_PASSWORD = random_password.admin_password.result
  })
}

# Quyền tối thiểu cho External Secrets Operator: chỉ đọc đúng secret ở trên.
data "aws_iam_policy_document" "external_secrets" {
  statement {
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
    ]
    resources = [aws_secretsmanager_secret.app.arn]
  }
}

resource "aws_iam_policy" "external_secrets" {
  name        = "${var.project_name}-external-secrets"
  description = "Doc secret ${var.project_name}/app trong Secrets Manager"
  policy      = data.aws_iam_policy_document.external_secrets.json
}

module "external_secrets_irsa" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "~> 5.0"

  role_name = "${var.project_name}-external-secrets"

  role_policy_arns = {
    read_app_secret = aws_iam_policy.external_secrets.arn
  }

  oidc_providers = {
    main = {
      provider_arn = module.eks.oidc_provider_arn
      # Khớp với namespace và serviceAccount.name khi scripts/deploy-eks.sh cài chart external-secrets
      namespace_service_accounts = ["external-secrets:external-secrets"]
    }
  }
}

output "external_secrets_role_arn" {
  description = "ARN role IRSA, gắn vào ServiceAccount external-secrets khi cài bằng Helm"
  value       = module.external_secrets_irsa.iam_role_arn
}

output "app_secret_name" {
  description = "Tên secret trong Secrets Manager chứa bí mật của ứng dụng"
  value       = aws_secretsmanager_secret.app.name
}
