locals {
  tunnel_write_permission_id = one([
    for group in data.cloudflare_account_api_token_permission_groups_list.all.result :
    group.id
    if group.name == "Cloudflare Tunnel Write" && contains(group.scopes, "com.cloudflare.api.account")
  ])
}

# The Gateway controller owns the ingress configuration of this tunnel.
resource "cloudflare_zero_trust_tunnel_cloudflared" "suzume" {
  account_id = local.nvirellia_account_id
  name       = "nsphere-suzume"
  config_src = "cloudflare"
}

data "cloudflare_zero_trust_tunnel_cloudflared_token" "suzume" {
  account_id = local.nvirellia_account_id
  tunnel_id  = cloudflare_zero_trust_tunnel_cloudflared.suzume.id
}

resource "cloudflare_account_token" "tunnel_controller" {
  account_id = local.nvirellia_account_id
  name       = "suzume-tunnel-controller"

  policies = [
    {
      effect            = "allow"
      permission_groups = [{ id = local.tunnel_write_permission_id }]
      resources = jsonencode({
        "com.cloudflare.api.account.${local.nvirellia_account_id}" = "*"
      })
    },
  ]

  lifecycle {
    create_before_destroy = true
  }
}

resource "onepassword_item" "tunnel_controller" {
  vault    = data.onepassword_vault.kubernetes.uuid
  title    = "Cloudflare Tunnel Controller"
  category = "login"
  username = local.nvirellia_account_id
  password = cloudflare_account_token.tunnel_controller.value
}

resource "onepassword_item" "tunnel_connector" {
  vault    = data.onepassword_vault.kubernetes.uuid
  title    = "Cloudflare Tunnel Connector"
  category = "login"
  username = cloudflare_zero_trust_tunnel_cloudflared.suzume.id
  password = sensitive(data.cloudflare_zero_trust_tunnel_cloudflared_token.suzume.token)
}

resource "cloudflare_dns_record" "monitoring" {
  zone_id = local.nvirellia_zone_id
  name    = "grafana.nvirellia.im"
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.suzume.id}.cfargotunnel.com"
  proxied = true
  ttl     = 1
}

resource "cloudflare_dns_record" "misskey" {
  zone_id = local.nvirellia_zone_id
  name    = "misskey.nvirellia.im"
  type    = "CNAME"
  content = "${cloudflare_zero_trust_tunnel_cloudflared.suzume.id}.cfargotunnel.com"
  proxied = true
  ttl     = 1
}
