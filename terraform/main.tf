locals {
  vms = {
    lb   = { role = "lb", packages = ["nginx", "curl", "apache2-utils"] }
    web1 = { role = "web", packages = ["python3-flask", "python3-redis", "curl"] }
    web2 = { role = "web", packages = ["python3-flask", "python3-redis", "curl"] }
    data = { role = "data", packages = ["redis-server", "curl"] }
  }
}

resource "cloudstack_instance" "vm" {
  for_each         = local.vms
  name             = "strike-${each.key}-${var.name_prefix}"
  display_name     = "strike-${each.key}-${var.name_prefix}"
  service_offering = data.cloudstack_service_offering.small.id
  network_id       = var.shared_network_id
  template         = data.cloudstack_template.ubuntu.id
  zone             = data.cloudstack_zone.dku.name
  root_disk_size   = 20
  expunge          = true

  user_data = templatefile("${path.module}/templates/cloud-init.tftpl", {
    role           = each.value.role
    packages       = each.value.packages
    ssh_public_key = var.ssh_public_key
  })
}