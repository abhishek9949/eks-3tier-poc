output "argocd_ui" {
  value = "kubectl -n argocd port-forward svc/argocd-server 8443:443   # then https://localhost:8443"
}
