#!/usr/bin/env bash
set -Eeuo pipefail
shopt -s inherit_errexit extglob nullglob globstar lastpipe shift_verbose

echo "acme准备环节"
# shellcheck source=./lib.sh
source /opt/lib.sh

# shellcheck source=/dev/null
source /entrypoint/library/builder-shared-functions.sh

declare -a DOMAINS=()
deserialize_variable_array DOMAINS
if [[ ${#DOMAINS[@]} -eq 0 ]]; then
	die "缺少DOMAINS变量"
fi

info "准备处理${#DOMAINS[@]}个域名: ${DOMAINS[*]}"

## prepare acme.sh config
info "创建配置文件..."
mkdir -p "$LE_WORKING_DIR"
cat <<-EOF >"$ACCOUNT_CONF_PATH"
	DEFAULT_ACME_SERVER="$SERVER"
	ACCOUNT_KEY_PATH='/opt/data/account.key'
	ACCOUNT_EMAIL='${ACCOUNT_EMAIL:-"admin@example.com"}'
	USER_AGENT='containers/acme(https://github.com/gongt/containers)'
	USER_PATH='/usr/bin:/usr/local/bin'
	LOG_FILE='/log/common.log'
EOF

if [[ ${SMTP_TO+found} == found ]] && [[ $SMTP_TO ]]; then
	info "准备邮件通知配置..."

	cat <<-EOF >"$ACCOUNT_CONF_PATH"
		NOTIFY_LEVEL='2'
		NOTIFY_HOOK='smtp'
	EOF
else
	info_warn "未配置 SMTP_TO，邮件通知将被禁用"
fi

case "$DNS_SERVER" in
cf)
	info "检查 DDNS服务器 是否可用: api.cloudflare.com"
	try_nslookup api.cloudflare.com
	;;
*)
	die "不兼容的DDNS服务器 ${DNS_SERVER}"
	;;
esac

case "$SERVER" in
letsencrypt)
	info "向 letsencrypt 注册账户"
	try_nslookup prod.api.letsencrypt.org
	acme --update-account --server letsencrypt ||
		acme --register-account --server letsencrypt
	;;
zerossl)
	info "向 zerossl 注册账户"
	acme --update-account --server zerossl ||
		acme --register-account --server zerossl \
			--eab-kid "$EABID" \
			--eab-hmac-key "$EABKEY"
	;;
*)
	die "不兼容的证书服务器 ${SERVER}"
	;;
esac

export TEMP_DISABLE_RELOAD=1

for DOMAIN in "${DOMAINS[@]}"; do
	reset_args

	if [[ $DOMAIN == *:* ]]; then
		# dns分离模式，格式为 目标域名:验证域名
		AUTH_DOMAIN=${DOMAIN#*:}
		TARGET_DOMAIN=${DOMAIN%:*}
	else
		AUTH_DOMAIN=
		TARGET_DOMAIN=${DOMAIN}
	fi

	push_args "$TARGET_DOMAIN" "$AUTH_DOMAIN"
	create_nginx_config "$TARGET_DOMAIN"

	if ! acme --install-cert --ecc "${BASE_ARGS[@]}"; then
		info "为域名 $TARGET_DOMAIN (auth: $AUTH_DOMAIN) 签发证书..."
		acme --issue --dns "dns_$DNS_SERVER" "${BASE_ARGS[@]}" || die "无法为域名 $TARGET_DOMAIN 签发证书"
	fi
done

info_success "准备完成，即将启动证书续期"
export TEMP_DISABLE_RELOAD=
acme --renew-all || die "初始续期失败"
