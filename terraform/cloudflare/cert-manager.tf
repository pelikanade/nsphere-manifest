data "cloudflare_zones" "nvirellia_im" {
  name   = "nvirellia.im"
  status = "active"

  lifecycle {
    postcondition {
      condition     = length(self.result) == 1 && self.result[0].name == "nvirellia.im"
      error_message = "Expected an active Cloudflare zone for nvirellia.im."
    }
  }
}

data "cloudflare_account_api_token_permission_groups_list" "all" {
  account_id = local.nvirellia_account_id
}

locals {
  nvirellia_zone_id    = data.cloudflare_zones.nvirellia_im.result[0].id
  nvirellia_account_id = data.cloudflare_zones.nvirellia_im.result[0].account.id
  dns_write_permission_id = one([
    for group in data.cloudflare_account_api_token_permission_groups_list.all.result :
    group.id
    if group.name == "DNS Write" && contains(group.scopes, "com.cloudflare.api.account.zone")
  ])
  zone_read_permission_id = one([
    for group in data.cloudflare_account_api_token_permission_groups_list.all.result :
    group.id
    if group.name == "Zone Read" && contains(group.scopes, "com.cloudflare.api.account.zone")
  ])
}

resource "cloudflare_account_token" "cert_manager" {
  account_id = local.nvirellia_account_id
  name       = "cert-manager"

  policies = [
    {
      effect = "allow"
      permission_groups = [
        for id in sort([
          local.dns_write_permission_id,
          local.zone_read_permission_id,
          ]) : {
          id = id
        }
      ]
      resources = jsonencode({
        "com.cloudflare.api.account.zone.${local.nvirellia_zone_id}" = "*"
      })
    },
  ]

  lifecycle {
    create_before_destroy = true
  }
}

data "onepassword_vault" "kubernetes" {
  name = "Neko Sphere Kubernetes"
}

resource "onepassword_item" "cert_manager" {
  vault    = data.onepassword_vault.kubernetes.uuid
  title    = "Cloudflare cert-manager"
  category = "password"
  password = cloudflare_account_token.cert_manager.value
}
