variable "region" {
  type    = string
  default = "ap-south-1"
}
variable "environment" {
  type = string
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "environment must be staging or production."
  }
}
variable "image" {
  type        = string
  description = "Image to run on first boot (public GHCR image)."
}
variable "instance_type" {
  type    = string
  default = "t3.micro"
}
variable "allowed_cidrs" {
  type    = list(string)
  default = ["0.0.0.0/0"]
}
variable "log_retention_days" {
  type    = number
  default = 14
}
