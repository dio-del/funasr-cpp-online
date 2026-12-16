#!/bin/bash
# ============================================================================
# 从麒麟官方 yum 源构建一个最小化的「银河麒麟高级服务器 V10 SP3」rootfs，
# 并 docker import 成一个可用的基础镜像。
#
# 为什么需要这个脚本？
#   麒麟的容器镜像（ddn-kylin/kylin 等）在 Docker Hub 上返回 **403**（受限访问，
#   需华为云账号认证），公开渠道拿不到。实测校准：
#       library/alpine        -> 200
#       openeuler/openeuler   -> 200
#       ddn-kylin/kylin       -> 403   ← 存在但需授权
#       ddn-kylin/ubase       -> 403
#   但麒麟的**官方 yum 源是完全公开的**：
#       https://update.cs2c.com.cn/NS/V10/V10SP3/os/adv/lic/{base,updates}/<arch>/
#   所以这里用「引导容器 + dnf --installroot」的办法，把麒麟的包装进一个空目录，
#   产出一个**货真价实的麒麟 V10 SP3** rootfs —— 里面装的都是麒麟官方源里的包。
#
# 用法：
#   ARCH=aarch64 ./build-kylin-base.sh
#   ARCH=x86_64  IMAGE=my-kylin:10-sp3 ./build-kylin-base.sh
#
# 可用环境变量：
#   ARCH         目标架构：aarch64（默认）| x86_64 | loongarch64
#   IMAGE        产出镜像名（默认 funasr-kylin-base:10-sp3）
#   BOOTSTRAP    引导镜像（默认 openeuler/openeuler:24.03-lts，仅用来跑 dnf）
#   REPO_ROOT    麒麟源根（默认官方 update.cs2c.com.cn）
# ============================================================================
set -euo pipefail

ARCH="${ARCH:-aarch64}"
IMAGE="${IMAGE:-funasr-kylin-base:10-sp3}"
BOOTSTRAP="${BOOTSTRAP:-openeuler/openeuler:24.03-lts}"
REPO_ROOT="${REPO_ROOT:-https://update.cs2c.com.cn/NS/V10/V10SP3/os/adv/lic}"
RELEASEVER="10-SP3"

case "$ARCH" in
  aarch64|x86_64|loongarch64) ;;
  *) echo "错误: ARCH 只能是 aarch64 / x86_64 / loongarch64（当前: $ARCH）" >&2; exit 1 ;;
esac

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT

echo "==> 构建参数"
echo "    ARCH      = $ARCH"
echo "    IMAGE     = $IMAGE"
echo "    BOOTSTRAP = $BOOTSTRAP"
echo "    源        = $REPO_ROOT/{base,updates}/$ARCH"

# ---------------------------------------------------------------------------
# 引导容器里用 dnf --installroot 把麒麟包装进空目录。
#
# 关键点：
#   * --installroot 装到 /out，与引导容器自身的文件系统完全隔离，
#     所以引导容器是 openEuler（glibc 2.38）也没关系 —— 产出的 rootfs 里
#     装的仍然是麒麟自己的 glibc 2.28。
#   * --releasever 统一指定，麒麟源目录里没有 releasever 这一层，
#     不指定会导致 dnf 报 "Releasever for repo ... is not equal"。
#   * gpgcheck=0 —— 麒麟源未在仓库目录内提供 GPG key。若贵方要求包完整性
#     校验，请导入麒麟官方 GPG key 后改回 gpgcheck=1。
# ---------------------------------------------------------------------------
echo "==> 在引导容器里安装麒麟包到独立 rootfs"
docker run --rm \
  -v "$WORKDIR:/out" \
  "$BOOTSTRAP" \
  bash -euxo pipefail -c '
    REPO_ROOT="$1"; ARCH="$2"; RELEASEVER="$3"
    cat > /etc/yum.repos.d/kylin.repo <<EOF
[kylin-base]
name=Kylin V10 SP3 - base ($ARCH)
baseurl=${REPO_ROOT}/base/${ARCH}/
enabled=1
gpgcheck=0
skip_if_unavailable=0

[kylin-updates]
name=Kylin V10 SP3 - updates ($ARCH)
baseurl=${REPO_ROOT}/updates/${ARCH}/
enabled=1
gpgcheck=0
skip_if_unavailable=0
EOF

    # 只用麒麟源，不碰引导容器自带的 openEuler 源
    dnf --installroot=/out \
        --releasever="${RELEASEVER}" \
        --disablerepo="*" \
        --enablerepo=kylin-base \
        --enablerepo=kylin-updates \
        --setopt=install_weak_deps=False \
        --setopt=tsflags=nodocs \
        install -y \
          bash \
          coreutils \
          diffutils \
          findutils \
          gawk \
          grep \
          gzip \
          sed \
          tar \
          which \
          util-linux \
          filesystem \
          setup \
          basesystem \
          glibc \
          glibc-all-langpacks \
          rpm \
          dnf \
          dnf-plugins-core \
          python3 \
          openssl-libs \
          ca-certificates \
          libstdc++ \
          libgcc \
          tzdata \
          ncurses

    # dnf --installroot 会留下宿主的 /etc/resolv.conf 等痕迹，这里清干净，
    # 让导出的 rootfs 只含麒麟自己的内容。
    rm -f /out/etc/resolv.conf /out/etc/host.conf
    rm -rf /out/var/log/* /out/tmp/* /out/var/tmp/*

    echo "==> rootfs 中的关键包："
    rpm --root=/out -qa | sort | grep -E "^(glibc|gcc|libstdc|openssl-libs|bash|coreutils|rpm|dnf)-" || true
  ' _ "$REPO_ROOT" "$ARCH" "$RELEASEVER"

# ---------------------------------------------------------------------------
# 校验 rootfs 确实是麒麟而不是 openEuler
# ---------------------------------------------------------------------------
echo "==> 校验 rootfs 的发行版标识"
if [ -f "$WORKDIR/etc/os-release" ]; then
  grep -E '^(NAME|VERSION|ID)=' "$WORKDIR/etc/os-release" || true
else
  echo "错误: rootfs 里没有 etc/os-release，构建失败" >&2
  exit 1
fi

if ! grep -qiE 'kylin' "$WORKDIR/etc/os-release"; then
  echo "错误: rootfs 不是麒麟系统（os-release 里没有 Kylin）" >&2
  exit 1
fi

# ---------------------------------------------------------------------------
# docker import 成镜像
# ---------------------------------------------------------------------------
echo "==> 导入为镜像 $IMAGE"
docker import \
  --change 'CMD ["/bin/bash"]' \
  "$WORKDIR" "$IMAGE"

echo "==> 镜像信息："
docker images "$IMAGE"

echo
echo "✅ 完成。基础镜像：$IMAGE"
echo "   下一步可以构建应用镜像："
echo "     docker build -f src/websocket/docker/Dockerfile.kylin \\"
echo "       --build-arg BASE_IMAGE=$IMAGE \\"
echo "       -t funasr-wss-kylin:arm64 <构建上下文>"
