###############################################################################
# DigitalOcean / DOKS
# Every resource is gated on local.is_do so nothing here is created unless the
# workspace is "do". All cross-references use [0] indexing.
###############################################################################

resource "digitalocean_vpc" "this" {
  count = local.is_do

  name     = "${var.project}-vpc"
  region   = var.do_region
  ip_range = var.do_vpc_cidr
}

resource "digitalocean_kubernetes_cluster" "this" {
  count = local.is_do

  name     = var.cluster_name
  region   = var.do_region
  version  = var.do_k8s_version
  vpc_uuid = digitalocean_vpc.this[0].id

  node_pool {
    name       = var.project
    size       = var.do_node_size
    node_count = var.node_count
  }

  # DigitalOcean tags are a flat list of strings, so var.tags (a map) is
  # flattened to "key:value" tokens.
  tags = [for k, v in var.tags : "${k}:${v}"]
}
