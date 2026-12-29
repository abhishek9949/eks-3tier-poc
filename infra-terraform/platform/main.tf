resource "helm_release" "alb_controller" {
  name       = "aws-load-balancer-controller"
  namespace  = "kube-system"
  repository = "https://aws.github.io/eks-charts"
  chart      = "aws-load-balancer-controller"
  version    = "3.8.0" # keep in step with infra/policies/alb-controller-*.json
  values = [yamlencode({
    clusterName    = local.infra.cluster_name
    region         = var.region
    vpcId          = local.infra.vpc_id # pods cannot ask IMDS (hop limit 1)
    replicaCount   = 1
    serviceAccount = { create = true, name = "aws-load-balancer-controller" }
    resources      = { requests = { cpu = "25m", memory = "80Mi" }, limits = { memory = "200Mi" } }
  })]
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "10.20.14"
  timeout          = 600
  values           = [file("${path.module}/argocd-values.yaml")]
  # The controller's webhook must be up before other Services are created.
  depends_on = [helm_release.alb_controller]
}

# AppProject + Application + RBAC. A chart rather than kubernetes_manifest, which
# would need the Argo CD CRDs to exist at plan time.
resource "helm_release" "gitops" {
  name      = "gitops"
  namespace = "argocd"
  chart     = "${path.module}/charts/gitops"
  values = [yamlencode({
    repoURL   = var.gitops_repo_url
    branch    = var.gitops_branch
    namespace = local.infra.app_namespace
    # Environment facts flow from Terraform, so no account ID or endpoint is committed to Git.
    appValues = {
      registry = local.infra.ecr_registry
      vpcCidr  = local.infra.vpc_cidr
      aws      = { region = var.region }
      db = {
        host            = local.infra.db_host
        masterSecretArn = local.infra.db_master_secret_arn
      }
      demoUserSecretArn = local.infra.demo_user_secret_arn
      ingress = {
        enabled        = var.ingress.enabled
        host           = var.ingress.host
        certificateArn = var.ingress.certificate_arn
        inboundCidrs   = var.ingress.inbound_cidrs
      }
    }
  })]
  depends_on = [helm_release.argocd]
}
