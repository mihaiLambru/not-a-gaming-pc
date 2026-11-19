data "hcloud_server_type" "candidates" {
  for_each = toset([var.server_type, var.fallback_server_type])
  name     = each.key
}

locals {
  # Every (type, location) pair Hetzner can deliver right now, preferred type and location first.
  placements = flatten([
    for type in [var.server_type, var.fallback_server_type] : [
      for location in var.locations : { type = type, location = location }
      if anytrue([
        for l in data.hcloud_server_type.candidates[type].locations : l.name == location && l.available
      ])
    ]
  ])
}

check "placement_available" {
  assert {
    condition     = length(local.placements) > 0
    error_message = "Neither ${var.server_type} nor ${var.fallback_server_type} is currently available in ${join(", ", var.locations)}."
  }
}

# Remembers the placement chosen when the server was created, so later availability
# changes don't resize or move it. Changing server_type picks a new placement.
resource "terraform_data" "placement" {
  input            = try(local.placements[0], null)
  triggers_replace = [var.server_type, var.fallback_server_type]

  lifecycle {
    ignore_changes = [input]
  }
}

resource "hcloud_firewall" "closed" {
  name = "${var.server_name}-closed"
  # No rules: all inbound traffic from the internet is dropped.
  # Tailscale only needs outbound connections.
}

# Hetzner emails a root password when a server has no SSH key. This key is never
# used: sshd is disabled and all access goes through Tailscale SSH.
resource "tls_private_key" "unused" {
  algorithm = "ED25519"
}

resource "hcloud_ssh_key" "unused" {
  name       = "${var.server_name}-unused"
  public_key = tls_private_key.unused.public_key_openssh
}

# Single-use key that joins the server to the tailnet on first boot. It is readable
# through the metadata service, so it must be worthless once used.
resource "tailscale_tailnet_key" "bootstrap" {
  reusable      = false
  ephemeral     = false
  preauthorized = true
  expiry        = 3600
  tags          = ["tag:devbox"]
  description   = "${var.server_name} bootstrap"
}

resource "hcloud_server" "devbox" {
  name               = var.server_name
  server_type        = terraform_data.placement.output.type
  location           = terraform_data.placement.output.location
  image              = var.image
  ssh_keys           = [hcloud_ssh_key.unused.id]
  firewall_ids       = [hcloud_firewall.closed.id]
  keep_disk          = true # lets the server be scaled back down after a resize
  delete_protection  = true
  rebuild_protection = true

  user_data = templatefile("${path.module}/../cloud-init/cloud-init.yaml.tftpl", {
    hostname           = var.server_name
    admin_user         = var.admin_user
    tailscale_auth_key = tailscale_tailnet_key.bootstrap.key
  })

  public_net {
    ipv4_enabled = true # GitHub has no IPv6, so outbound IPv4 is required
    ipv6_enabled = true
  }

  lifecycle {
    prevent_destroy = true
    # Any of these would recreate the server and wipe its disk.
    ignore_changes = [user_data, image, location, ssh_keys]
  }
}
