variable "server_type" {
  description = "Preferred Hetzner server type. Changing it later resizes the server in place (the disk is kept). Resizing can't switch between Arm (cax*) and x86 (cx*, cpx*)."
  type        = string
  default     = "cax11"
}

variable "fallback_server_type" {
  description = "Server type used when server_type is not available in any of the locations. Keep it on the same architecture."
  type        = string
  default     = "cax21"
}

variable "locations" {
  description = "Hetzner locations to try, in order of preference."
  type        = list(string)
  default     = ["nbg1"]
}

variable "server_name" {
  description = "Hetzner server name and Tailscale hostname."
  type        = string
  default     = "not-a-gaming-pc"
}

variable "image" {
  description = "Hetzner OS image. Only used when the server is created."
  type        = string
  default     = "ubuntu-24.04"
}

variable "admin_user" {
  description = "Admin user with sudo. Client users are managed by scripts/setup.sh."
  type        = string
  default     = "mihai"
}
