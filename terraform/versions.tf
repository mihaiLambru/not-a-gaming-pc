terraform {
  required_version = ">= 1.9"

  # Organization and workspace come from TF_CLOUD_ORGANIZATION and TF_WORKSPACE.
  # The workspace must use the "Local" execution mode so runs happen in GitHub Actions.
  cloud {}

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.70"
    }
    tailscale = {
      source  = "tailscale/tailscale"
      version = "~> 0.30"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.4"
    }
  }
}

# Reads HCLOUD_TOKEN.
provider "hcloud" {}

# Reads TAILSCALE_OAUTH_CLIENT_ID and TAILSCALE_OAUTH_CLIENT_SECRET.
provider "tailscale" {}
