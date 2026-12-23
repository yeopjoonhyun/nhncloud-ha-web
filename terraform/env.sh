# 사용법: source env.sh
# Mac 키체인에 있는 값을 현재 터미널에만 넣는다. 이 파일에는 비밀 값이 없다.
_get() { security find-generic-password -s nhncloud-ha-web -a "$1" -w; }
export TF_VAR_user_id="$(_get user_id)"
export TF_VAR_tenant_id="$(_get tenant_id)"
export TF_VAR_api_password="$(_get api_password)"
export TF_VAR_my_ip="$(curl -4 -fsS https://checkip.amazonaws.com)"
unset -f _get
