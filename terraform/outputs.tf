output "site_url" {
  description = "웹사이트 주소 (로드 밸런서)"
  value       = "http://${nhncloud_networking_floatingip_v2.lb.address}"
}

output "web_1_public_ip" {
  description = "SSH로 접속할 web-1의 공개 주소"
  value       = nhncloud_networking_floatingip_v2.web_1.address
}

output "web_2_private_ip" {
  description = "web-1을 거쳐 접속할 web-2의 내부 주소"
  value       = nhncloud_compute_instance_v2.web["web-2"].access_ip_v4
}

output "health_check" {
  description = "지금 적용된 상태 확인 설정 (실험 기록에 사용)"
  value = {
    delay       = nhncloud_lb_monitor_v2.web.delay
    timeout     = nhncloud_lb_monitor_v2.web.timeout
    max_retries = nhncloud_lb_monitor_v2.web.max_retries
  }
}
