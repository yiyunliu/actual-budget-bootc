variable "google_client_secret" {
  type        = string
  description = "OpenID client secret for Actual Budget"
  ephemeral   = true
  sensitive   = true
  default     = "placeholder-DONT-FORGET-TO-BUMP-VERSION"
}