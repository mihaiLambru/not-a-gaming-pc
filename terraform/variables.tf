variable "server_types" {
  description = "Hetzner server types to try, in order of preference. The first one in stock in any of the locations is used. Changing the list resizes the server in place. Resizing can't switch between Arm (cax*) and x86 (cx*, cpx*), so keep them all on one architecture."
  type        = list(string)
  default     = ["cax21", "cax31", "cax41"]

  validation {
    condition     = length(var.server_types) > 0
    error_message = "server_types needs at least one server type."
  }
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
