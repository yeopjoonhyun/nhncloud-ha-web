# 아래 네 값은 파일에 적지 않는다. env.sh가 TF_VAR_이름 환경 변수로 넣어 준다.
variable "user_id" {
  description = "콘솔의 API 엔드포인트 설정에서 확인한 API 사용자 ID"
  type        = string
}

variable "tenant_id" {
  description = "콘솔의 API 엔드포인트 설정에서 확인한 테넌트 ID"
  type        = string
}

variable "api_password" {
  description = "콘솔의 API 엔드포인트 설정에서 정한 API 비밀번호"
  type        = string
  sensitive   = true
}

variable "my_ip" {
  description = "SSH를 허용할 내 공인 IPv4 주소. /32 없이 주소만 적는다."
  type        = string

  validation {
    condition     = can(cidrhost("${var.my_ip}/32", 0)) && var.my_ip != "0.0.0.0"
    error_message = "my_ip에는 내 공인 IPv4 주소 하나만 적으세요. 예: 203.0.113.10"
  }
}

variable "public_key_path" {
  description = "서버에 등록할 SSH 공개 키(RSA) 파일. 개인 키가 아니라 .pub 파일이다."
  type        = string
  default     = "~/.ssh/nhncloud-ha-web-rsa.pub"
}

# 장애 실험에서 바꿔 가며 비교하는 값. 기본값은 공식 Terraform 가이드의 예시와 같다.
variable "health_check" {
  description = "로드 밸런서 상태 확인: 간격(초), 응답 대기(초), 최대 재시도 횟수"
  type = object({
    delay       = number
    timeout     = number
    max_retries = number
  })
  default = {
    delay       = 20
    timeout     = 10
    max_retries = 5
  }

  validation {
    condition     = var.health_check.timeout < var.health_check.delay
    error_message = "timeout은 delay보다 작아야 합니다."
  }
}
