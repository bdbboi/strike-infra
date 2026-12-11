variable "api_url" {
  description = "CloudStack API endpoint"
  type        = string
  default     = "https://dku.kloud.zone/client/api"
}

variable "api_key" {
  description = "API Key"
  type        = string
  sensitive   = true
}

variable "secret_key" {
  description = "Secret Key"
  type        = string
  sensitive   = true
}

variable "name_prefix" {
  description = "학번. VM 이름 접미사"
  type        = string
}

variable "shared_network_id" {
  description = "Shared Network ID"
  type        = string
}

variable "web_count" {
  description = "웹 서버 대수"
  type        = number
  default     = 2
}

variable "vm_password" {
  description = "ubuntu 계정 비밀번호 (실습용)"
  type        = string
  default     = "ubuntu"
}