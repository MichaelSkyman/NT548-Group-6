# IAM role cho Cluster Autoscaler (IRSA), cùng cách làm với iam_alb_controller.tf.
#
# Cluster Autoscaler chạy trong pod ở kube-system. Khi có pod `Pending` vì hết chỗ, nó tăng
# desired capacity của Auto Scaling Group sau node group (tối đa max_size trong eks.tf); node nào
# vắng việc một lúc thì rút bớt (không xuống dưới min_size).
#
# ASG của managed node group được EKS tự gắn tag k8s.io/cluster-autoscaler/enabled và
# k8s.io/cluster-autoscaler/<tên cluster>, nên autoscaler tự tìm ra (auto-discovery), không phải khai báo tên ASG.
# Policy của module chỉ cho sửa ASG có tag của đúng cluster này.
module "cluster_autoscaler_irsa" {
  source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
  version = "~> 5.0"

  role_name = "${var.project_name}-cluster-autoscaler"

  attach_cluster_autoscaler_policy = true
  cluster_autoscaler_cluster_names = [module.eks.cluster_name]

  oidc_providers = {
    main = {
      provider_arn = module.eks.oidc_provider_arn
      # Khớp với rbac.serviceAccount.name mà scripts/deploy-eks.sh đặt khi cài chart cluster-autoscaler
      namespace_service_accounts = ["kube-system:cluster-autoscaler"]
    }
  }
}

output "cluster_autoscaler_role_arn" {
  description = "ARN role IRSA, gắn vào ServiceAccount cluster-autoscaler khi cài bằng Helm"
  value       = module.cluster_autoscaler_irsa.iam_role_arn
}
