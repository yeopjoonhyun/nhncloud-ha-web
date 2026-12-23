locals {
  # 서버를 서로 다른 가용성 영역에 두어 한 영역의 장애가 두 서버에 함께 번지지 않게 한다.
  servers = {
    web-1 = "kr-pub-a"
    web-2 = "kr-pub-b"
  }
}

# --- 이미 있는 것 조회 ---

data "nhncloud_images_image_v2" "ubuntu" {
  name_regex  = "^Ubuntu Server 24\\.04[.0-9]* LTS \\("
  most_recent = true
}

data "nhncloud_compute_flavor_v2" "small" {
  name = "m2.c1m2"
}

data "nhncloud_networking_vpc_v2" "public" {
  name = "Public Network"
}

# --- 네트워크 ---

resource "nhncloud_networking_vpc_v2" "main" {
  name   = "ha-web-vpc"
  cidrv4 = "10.0.0.0/16"
}

resource "nhncloud_networking_routingtable_v2" "main" {
  name   = "ha-web-rt"
  vpc_id = nhncloud_networking_vpc_v2.main.id
}

resource "nhncloud_networking_internet_gateway_v2" "main" {
  name                = "ha-web-igw"
  external_network_id = data.nhncloud_networking_vpc_v2.public.id
}

resource "nhncloud_networking_routingtable_attach_gateway_v2" "main" {
  routingtable_id = nhncloud_networking_routingtable_v2.main.id
  gateway_id      = nhncloud_networking_internet_gateway_v2.main.id
}

resource "nhncloud_networking_vpcsubnet_v2" "main" {
  name            = "ha-web-subnet"
  vpc_id          = nhncloud_networking_vpc_v2.main.id
  cidr            = "10.0.1.0/24"
  routingtable_id = nhncloud_networking_routingtable_v2.main.id
}

# --- 보안 그룹: 아래에 적은 접속만 허용 ---

resource "nhncloud_networking_secgroup_v2" "web" {
  name = "ha-web-sg"
}

resource "nhncloud_networking_secgroup_rule_v2" "http_from_subnet" {
  description       = "HTTP from load balancer subnet"
  security_group_id = nhncloud_networking_secgroup_v2.web.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 80
  port_range_max    = 80
  remote_ip_prefix  = nhncloud_networking_vpcsubnet_v2.main.cidr
}

resource "nhncloud_networking_secgroup_rule_v2" "ssh_from_me" {
  description       = "SSH from my IP"
  security_group_id = nhncloud_networking_secgroup_v2.web.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 22
  port_range_max    = 22
  remote_ip_prefix  = "${var.my_ip}/32"
}

# web-2에는 공개 주소가 없어 web-1을 거쳐 접속한다.
resource "nhncloud_networking_secgroup_rule_v2" "ssh_between_servers" {
  description       = "SSH between web servers"
  security_group_id = nhncloud_networking_secgroup_v2.web.id
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 22
  port_range_max    = 22
  remote_group_id   = nhncloud_networking_secgroup_v2.web.id
}

# --- 서버 2대 ---

resource "nhncloud_compute_keypair_v2" "main" {
  name       = "ha-web-key"
  public_key = trimspace(file(pathexpand(var.public_key_path)))
}

resource "nhncloud_networking_port_v2" "web" {
  for_each = local.servers

  name               = "ha-${each.key}-port"
  network_id         = nhncloud_networking_vpc_v2.main.id
  admin_state_up     = true
  security_group_ids = [nhncloud_networking_secgroup_v2.web.id]

  fixed_ip {
    subnet_id = nhncloud_networking_vpcsubnet_v2.main.id
  }
}

resource "nhncloud_compute_instance_v2" "web" {
  for_each = local.servers

  name              = "ha-${each.key}"
  availability_zone = each.value
  flavor_id         = data.nhncloud_compute_flavor_v2.small.id
  key_pair          = nhncloud_compute_keypair_v2.main.name
  user_data         = base64encode(file("${path.module}/install-nginx.sh"))

  network {
    port = nhncloud_networking_port_v2.web[each.key].id
  }

  block_device {
    uuid                  = data.nhncloud_images_image_v2.ubuntu.id
    source_type           = "image"
    destination_type      = "volume"
    volume_type           = "General HDD"
    volume_size           = 20
    boot_index            = 0
    delete_on_termination = true
  }

  depends_on = [nhncloud_networking_routingtable_attach_gateway_v2.main]
}

# --- 로드 밸런서 ---

resource "nhncloud_lb_loadbalancer_v2" "main" {
  name              = "ha-web-lb"
  vip_subnet_id     = nhncloud_networking_vpcsubnet_v2.main.id
  loadbalancer_type = "shared"
}

resource "nhncloud_lb_listener_v2" "http" {
  name            = "ha-web-http"
  loadbalancer_id = nhncloud_lb_loadbalancer_v2.main.id
  protocol        = "HTTP"
  protocol_port   = 80
}

resource "nhncloud_lb_pool_v2" "web" {
  name        = "ha-web-pool"
  listener_id = nhncloud_lb_listener_v2.http.id
  protocol    = "HTTP"
  lb_method   = "ROUND_ROBIN"
}

resource "nhncloud_lb_monitor_v2" "web" {
  name           = "ha-web-health"
  pool_id        = nhncloud_lb_pool_v2.web.id
  type           = "HTTP"
  url_path       = "/"
  http_method    = "GET"
  expected_codes = "200"
  delay          = var.health_check.delay
  timeout        = var.health_check.timeout
  max_retries    = var.health_check.max_retries
}

resource "nhncloud_lb_member_v2" "web" {
  for_each = local.servers

  pool_id       = nhncloud_lb_pool_v2.web.id
  subnet_id     = nhncloud_networking_vpcsubnet_v2.main.id
  address       = nhncloud_compute_instance_v2.web[each.key].access_ip_v4
  protocol_port = 80

  # 로드 밸런서가 서버 상태에 따라 스스로 바꾸는 값이다. 무시하지 않으면 매번 다시 만들려고 한다.
  lifecycle {
    ignore_changes = [operating_status]
  }
}

# --- 인터넷에서 접속할 공개 주소 2개: 로드 밸런서, web-1 ---

resource "nhncloud_networking_floatingip_v2" "lb" {
  pool = "Public Network"
}

resource "nhncloud_networking_floatingip_associate_v2" "lb" {
  floating_ip = nhncloud_networking_floatingip_v2.lb.address
  port_id     = nhncloud_lb_loadbalancer_v2.main.vip_port_id
  depends_on  = [nhncloud_networking_routingtable_attach_gateway_v2.main]
}

resource "nhncloud_networking_floatingip_v2" "web_1" {
  pool = "Public Network"
}

resource "nhncloud_networking_floatingip_associate_v2" "web_1" {
  floating_ip = nhncloud_networking_floatingip_v2.web_1.address
  port_id     = nhncloud_networking_port_v2.web["web-1"].id
  depends_on  = [nhncloud_compute_instance_v2.web]
}
