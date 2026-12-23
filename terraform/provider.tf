terraform {
  required_providers {
    nhncloud = {
      source  = "nhn-cloud/nhncloud"
      version = "1.0.10"
    }
  }
}

provider "nhncloud" {
  user_id   = var.user_id
  tenant_id = var.tenant_id
  password  = var.api_password
  auth_url  = "https://api-identity-infrastructure.nhncloudservice.com/v3"
  region    = "KR1"

  # user_id로 로그인할 때는 도메인을 함께 보내면 오류가 나서 기본값을 비운다.
  default_domain = ""

  # 기본 주소(/v2.1)는 서버 사양의 id를 빼고 응답해 provider 1.0.10이 오류를 낸다.
  # id를 주는 /v2 주소를 지정한다.
  endpoint_overrides = {
    compute = "https://kr1-api-instance-infrastructure.nhncloudservice.com/v2/${var.tenant_id}/"
  }
}
