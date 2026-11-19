output "server_type" {
  value = hcloud_server.devbox.server_type
}

output "location" {
  value = hcloud_server.devbox.location
}

output "tailscale_hostname" {
  value = var.server_name
}
