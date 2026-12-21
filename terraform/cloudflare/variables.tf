variable "state_passphrase" {
  description = "Passphrase used to derive the OpenTofu state and plan encryption key."
  type        = string
  sensitive   = true

  validation {
    condition = (
      length(trimspace(var.state_passphrase)) >= 16 &&
      upper(trimspace(var.state_passphrase)) != "PLACEHOLDER"
    )
    error_message = "Set a non-placeholder state encryption passphrase of at least 16 characters in 1Password."
  }
}
