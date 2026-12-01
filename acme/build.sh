#!/usr/bin/env bash

set -Eeuo pipefail

cd "$(dirname "$(realpath "${BASH_SOURCE[0]}")")"
source ../common/functions-build.sh

### Runtime Base
record_last_base_name "ghcr.io/gongt/systemd-base-image:latest"
source ../systemd-base-image/include.sh
image_base
### Runtime Base END

### 安装openssl之类的
dnf_use_environment
dnf_install_step "acme" scripts/deps.lst
### 安装依赖 END

### 安装acme
STEP="安装acme.sh"
REPO="acmesh-official/acme.sh"
BRANCH=master
hash_install_acme() {
	http_get_github_last_commit_id_on_branch "$REPO" "$BRANCH"
	cat scripts/build-acme.sh
}
do_install_acme() {
	local MNT
	MNT=$(create_temp_dir "acme.install.source")

	download_github "$REPO" "$BRANCH"
	download_git_result_copy "$MNT" "$REPO" "$BRANCH"

	buildah run "--volume=$MNT:/mnt" \
		"--volume=$(pwd)/scripts/build-acme.sh:/tmp/_script.sh:ro" \
		"$1" bash /tmp/_script.sh

	control_ci summary "
# ACME

$(buildah run "$1" /opt/acme.sh/acme.sh --version 2>&1 | sed -E 's/^/> /g')

"
}
buildah_cache "acme" hash_install_acme do_install_acme
### 安装acme END

### 复制文件
STEP="复制文件"
merge_local_fs "acme"
### 复制文件 END

### 设置systemd
setup_systemd "acme" \
	enable "REQUIRE=acme.timer prepare.service"
### 设置systemd END

STEP="配置镜像信息"
buildah_config "acme" \
	--volume /opt/data --volume /etc/ACME
info "settings updated..."

buildah_finalize_image "acme" gongt/acme
info "Done!"
