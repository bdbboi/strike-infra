output "vm_ips" {
  description = "VM 사설 IP"
  value       = { for k, v in cloudstack_instance.vm : k => v.ip_address }
}