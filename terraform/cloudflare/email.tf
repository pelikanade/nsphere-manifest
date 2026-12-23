locals {
  email_sending_write_permission_id = one([
    for group in data.cloudflare_account_api_token_permission_groups_list.all.result :
    group.id
    if group.name == "Email Sending Write" && contains(group.scopes, "com.cloudflare.api.account")
  ])
}

resource "cloudflare_account_token" "email_sending" {
  account_id = local.nvirellia_account_id
  name       = "nsphere-email"

  policies = [
    {
      effect            = "allow"
      permission_groups = [{ id = local.email_sending_write_permission_id }]
      resources = jsonencode({
        "com.cloudflare.api.account.${local.nvirellia_account_id}" = "*"
      })
    },
  ]

  lifecycle {
    create_before_destroy = true
  }
}

# The default provider manages tokens but has no Email Sending permissions.
provider "cloudflare" {
  alias     = "email_sending"
  api_token = cloudflare_account_token.email_sending.value
}

resource "cloudflare_email_sending_subdomain" "primary" {
  provider = cloudflare.email_sending
  zone_id  = local.nvirellia_zone_id
  name     = "nvirellia.im"

  # Keep account confirmation and password reset links out of email previews.
  preview_enabled = false
}
