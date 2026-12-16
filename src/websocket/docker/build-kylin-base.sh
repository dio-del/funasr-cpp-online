#!/bin/bash
# ============================================================================
# 从麒麟官方 yum 源构建一个最小化的「银河麒麟高级服务器操作系统 V10 SP3」
# rootfs，并 docker import 成一个可用的基础镜像。
#
# 为什么需要这个脚本？
#   麒麟的容器镜像（ddn-kylin/kylin 等）在 Docker Hub 上返回 **403**（受限访问，
#   需华为云账号认证），公开渠道拿不到。实测校准（同一认证流程）：
#       library/alpine        -> 200
#       openeuler/openeuler   -> 200
#       ddn-kylin/kylin       -> 403   ← 存在但需授权
#       ddn-kylin/ubase       -> 403
#   但麒麟的**官方 yum 源是完全公开的**：
#       https://update.cs2c.com.cn/NS/V10/V10SP3/os/adv/lic/{base,updates}/<arch>/
#   所以这里用「引导容器 + dnf --installroot」把麒麟的包装进容器内的 /out，
#   再把 /out 打成 tar 流直接喂给 docker import，产出一个**货真价实的麒麟
#   V10 SP3** rootfs —— 里面装的都是麒麟官方源里的包。
#
# ============================================================================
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

echo "==> 构建参数"
echo "    ARCH      = $ARCH"
echo "    IMAGE     = $IMAGE"
echo "    BOOTSTRAP = $BOOTSTRAP"
echo "    源        = $REPO_ROOT/{base,updates}/$ARCH"

# tar 中转文件。容器把 rootfs 打成 tar 流写到 stdout，这里重定向到这个文件。
# 该文件由 host 用户创建（属 host 用户），清理时不会有权限问题 ——
# 而直接 bind mount 到 host 再删除会踩到「root 属主文件删不掉」的坑。
TARTMP="$(mktemp -t kylin-rootfs-XXXXXX.tar)"
trap 'rm -f "$TARTMP"' EXIT

# ---------------------------------------------------------------------------
# 引导容器里用 dnf --installroot 把麒麟包装进容器内的 /out，
# 校验通过后把 /out 打成 tar 流输出到 stdout，由宿主机管道给 docker import。
#
# 关键点：
#   * --installroot 装到 /out，与引导容器自身的文件系统完全隔离，
#     所以引导容器是 openEuler（glibc 2.38）也没关系 —— 产出的 rootfs 里
#     装的仍然是麒麟自己的 glibc 2.28。
#   * --releasever 统一指定，麒麟源目录里没有 releasever 这一层，
#     不指定会导致 dnf 报 "Releasever for repo ... is not equal"。
#   * gpgcheck=0 —— 构建期不校验包签名。原因见下方「GPG 校验」说明。
#   * kylin-release 必须装 —— /etc/os-release、/etc/kylin-release、
#     /etc/system-release 都由它提供，缺了就没有发行版标识。
# ---------------------------------------------------------------------------
echo "==> 在引导容器里安装麒麟包并打包 rootfs"

# 注意：tar 流的二进制内容会经过 stdout，所以容器内必须把 stdout 留给 tar，
# 所有 dnf 日志与 echo 逐条重定向到 stderr（>&2），否则 tar 数据会被日志污染，
# 导致 docker import 失败。
#
# 注意：**不要**用 "exec 1>&2" —— 那会把 stdout 整体指向 stderr，tar 也会
# 跟着写进 stderr，管道给 docker import 的就成了垃圾（实测踩过）。
docker run --rm \
  "$BOOTSTRAP" \
  bash -euxo pipefail -c '
    REPO_ROOT="$1"; ARCH="$2"; RELEASEVER="$3"
    # stdout（fd 1）必须**只**留给最后的 tar 流。
    # 正确做法：所有日志逐条用 >&2 重定向。

    mkdir -p /out

    # ---------------------------------------------------------------------
    # repo 配置必须写进 **installroot**（/out/etc/yum.repos.d），不是宿主。
    #
    # 原因：dnf 带 --installroot 时，会优先从 installroot 的
    # /etc/yum.repos.d/ 读 repo 配置；只有该目录不存在时才回退到宿主路径。
    # 而 kylin-repos 包正好会往 installroot 里装一个官方 repo 文件
    # /etc/yum.repos.d/kylin_aarch64.repo（repo id = ks10-adv-os /
    # ks10-adv-updates）。一旦它出现，dnf 就再也看不到我们定义的
    # kylin-base 了 —— 报错就是 "Error: Unknown repo: '\''kylin-base'\''"。
    #
    # 做法：把 repo 文件写在 installroot 里，并清空宿主的 repo 目录。
    # 这样无论 dnf 读哪个目录都只存在一份 kylin-base 定义，不会出现
    # "Repository already defined" 的冲突。
    # ---------------------------------------------------------------------
    mkdir -p /etc/yum.repos.d
    rm -f /etc/yum.repos.d/*.repo
    mkdir -p /out/etc/yum.repos.d
    rm -f /out/etc/yum.repos.d/*.repo
    cat > /out/etc/yum.repos.d/kylin.repo <<EOF
[kylin-base]
name=Kylin V10 SP3 - base ($ARCH)
baseurl=${REPO_ROOT}/base/${ARCH}/
enabled=1
gpgcheck=0

[kylin-updates]
name=Kylin V10 SP3 - updates ($ARCH)
baseurl=${REPO_ROOT}/updates/${ARCH}/
enabled=1
gpgcheck=0
EOF
    cat /out/etc/yum.repos.d/kylin.repo >&2

    # ---------------------------------------------------------------------
    # GPG 校验说明
    #
    # 麒麟官方 repo 文件里是 gpgcheck=1 + gpgkey=file:///etc/pki/rpm-gpg/
    # RPM-GPG-KEY-kylin，那个 key 由 **kylin-gpg-keys** 包提供。
    # 但构建期的第一笔事务里这个 key 还不存在于 installroot，签名校验会
    # 直接失败（无法自举）。所以构建期统一用 gpgcheck=0，
    # 同时把 kylin-gpg-keys 装进镜像 —— 成品镜像里就带官方公钥，
    # 运行时（以及任何离线环境）做 dnf 安装时可以正常开启签名校验。
    # ---------------------------------------------------------------------
    # 注意：必须用**数组**而不是字符串变量来拼 dnf 选项。
    # 若写成字符串 "--disablerepo=*" 再用 $dnf_opts 展开，未加引号的 * 会被
    # pathname expansion 替换成当前目录的文件名，选项就废了。
    dnf_opts=(
      --installroot=/out
      "--releasever=${RELEASEVER}"
      "--disablerepo=*"
      --enablerepo=kylin-base
      --enablerepo=kylin-updates
      --setopt=install_weak_deps=False
      --setopt=tsflags=nodocs
    )

    # 可见性检查：打印 dnf 实际看到的 repo 列表，失败时便于定位
    echo "==> dnf 可见的 repo 列表：" >&2
    dnf --installroot=/out "--releasever=${RELEASEVER}" repolist >&2 || true

    # 分两次安装：
    #   第一批：dnf + bash + coreutils + 官方 GPG key —— 让 rootfs 里先有
    #           可用的 shell 和包管理器，后续事务的 %post 脚本才能正常执行。
    #   第二批：其余全部依赖。
    dnf "${dnf_opts[@]}" install -y dnf bash coreutils kylin-gpg-keys >&2

    dnf "${dnf_opts[@]}" install -y \
          kylin-release \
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
          ncurses >&2

    # dnf --installroot 会把宿主 /etc/resolv.conf 之类的痕迹留在 rootfs 里，
    # 这里清干净，让导出的 rootfs 只含麒麟自己的内容。
    rm -f /out/etc/resolv.conf /out/etc/host.conf
    # 清掉 dnf 的元数据缓存（可达数百 MB），否则会白白撑大镜像
    rm -rf /out/var/cache/dnf
    rm -rf /out/var/log/* /out/tmp/* /out/var/tmp/* || true

    # --- 校验 rootfs 确实是麒麟，而不是 openEuler ---
    echo "==> 校验 rootfs 的发行版标识" >&2
    if [ ! -f /out/etc/os-release ]; then
      echo "错误: rootfs 里没有 etc/os-release（kylin-release 包没装上？）" >&2
      exit 1
    fi
    grep -E "^(NAME|VERSION|ID)=" /out/etc/os-release >&2 || true
    if ! grep -qiE "kylin" /out/etc/os-release; then
      echo "错误: rootfs 不是麒麟系统（os-release 里没有 Kylin）" >&2
      exit 1
    fi

    echo "==> rootfs 中的关键包：" >&2
    rpm --root=/out -qa | sort | grep -E "^(glibc|gcc|libstdc|openssl-libs|kylin-release|kylin-gpg-keys|kylin-repos|bash|coreutils|rpm|dnf)-" >&2 || true

    # --- 把 rootfs 打成 tar 流输出 ---
    echo "==> 输出 rootfs tar 流" >&2
    cd /out
    tar --numeric-owner --owner=0 --group=0 -cf - .
  ' _ "$REPO_ROOT" "$ARCH" "$RELEASEVER" \
  > "$TARTMP"

# 容器退出码非 0（dnf 失败等）时 tar 是不完整的 —— 必须在这里就挡住，
# 否则 docker import 会导出一个半截镜像，而真正的错误信息会被掩盖。
if ! tar -tf "$TARTMP" >/dev/null 2>&1; then
  echo "错误: rootfs tar 流不完整（容器内安装可能失败了），详见上方日志" >&2
  exit 1
fi
echo "==> rootfs tar 校验通过（$(tar -tf "$TARTMP" | wc -l) 个条目，$(du -h "$TARTMP" | cut -f1)）"

# 导入。tar 文件由 host 用户创建（属 host 用户，可正常删除），里面只是 tar
# 字节，不含任何 root 属主的文件 —— 所以清理时不会再有权限问题。
docker import \
  --change 'ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' \
  --change 'ENV LANG=C.UTF-8' \
  --change 'ENV TZ=Asia/Shanghai' \
  --change 'CMD ["/bin/bash"]' \
  - "$IMAGE" < "$TARTMP"

# ---------------------------------------------------------------------------
# 事后校验：镜像里必须确实是麒麟
# ---------------------------------------------------------------------------
echo "==> 校验导入后的镜像"
docker run --rm "$IMAGE" /bin/sh -c '
  set -e
  echo "--- /etc/os-release ---"
  cat /etc/os-release
  echo "--- 关键包 ---"
  rpm -q glibc libstdc++ openssl-libs kylin-release kylin-gpg-keys
  echo "--- glibc 版本 ---"
  ldd --version | head -1
  echo "--- /bin/bash 可用性 ---"
  /bin/bash -c "echo bash ok"
  echo "--- 官方 repo 文件与 GPG key ---"
  ls -1 /etc/yum.repos.d/ 2>/dev/null || true
  ls -1 /etc/pki/rpm-gpg/ 2>/dev/null || true
'

echo
echo "✅ 完成。基础镜像：$IMAGE"
echo "   下一步可以构建应用镜像："
echo "     docker build -f src/websocket/docker/Dockerfile.kylin \\"
echo "       --build-arg BASE_IMAGE=$IMAGE \\"
echo "       -t funasr-wss-kylin:arm64 <构建上下文>"
