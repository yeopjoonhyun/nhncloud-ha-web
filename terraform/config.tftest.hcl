# 실행: terraform test
# 가짜 provider를 쓰므로 클라우드에 접속하지 않고 요금도 나오지 않는다.
mock_provider "nhncloud" {}

variables {
  user_id         = "test"
  tenant_id       = "test"
  api_password    = "test"
  my_ip           = "203.0.113.10"
  public_key_path = "./outputs.tf" # 내용은 쓰이지 않고 파일만 있으면 된다.
}

run "ssh_is_open_only_to_my_ip" {
  command = plan

  assert {
    condition     = nhncloud_networking_secgroup_rule_v2.ssh_from_me.remote_ip_prefix == "203.0.113.10/32"
    error_message = "SSH는 내 IP 하나에서만 열려야 한다."
  }
}

run "servers_are_in_different_zones" {
  command = plan

  assert {
    condition     = length(distinct([for s in nhncloud_compute_instance_v2.web : s.availability_zone])) == 2
    error_message = "서버 두 대는 서로 다른 가용성 영역에 있어야 한다."
  }
}

run "rejects_ssh_open_to_everyone" {
  command = plan

  variables {
    my_ip = "0.0.0.0/0"
  }

  expect_failures = [var.my_ip]
}

run "rejects_zero_address" {
  command = plan

  variables {
    my_ip = "0.0.0.0"
  }

  expect_failures = [var.my_ip]
}
