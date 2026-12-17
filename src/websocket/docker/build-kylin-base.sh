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
#   运行时基座（精简 + 组件升级，交付用）：
#   PACKAGE_SET=runtime FEDORA_RPM_DIR=$PWD/fedora-rpms \
#     IMAGE=funasr-kylin-base:10-sp3 ./build-kylin-base.sh
#
# 可用环境变量：
#   ARCH         目标架构：aarch64（默认）| x86_64 | loongarch64
#   IMAGE        产出镜像名（默认 funasr-kylin-base:10-sp3）
#   BOOTSTRAP    引导镜像（默认自动挑选，见下方「引导镜像的硬性要求」）
#   REPO_ROOT    麒麟源根（默认官方 update.cs2c.com.cn）
#   PACKAGE_SET  builder（默认）| runtime，见下方「两种包集合」
#   FEDORA_RPM_DIR  runtime 模式下必填：放着 Fedora 44 的 glibc /
#                   glibc-common / openssl-libs 三个 rpm 的宿主机目录
#
# ============================================================================
# 两种包集合（PACKAGE_SET）
#
#   builder（默认，163 个包）
#       带 dnf / python3 / rpm / gcc 依赖链的「完整」麒麟 rootfs，
#       只用于 CI 里**编译**（编译基座必须与运行基座同为麒麟 ABI），
#       不会被交付给客户。
#
#   runtime（约 73 个包，交付基座。实测 dnf 会装 79 个，再 rpm -e 掉 6 个）
#       只装运行期真正用到的包，并做两件事：
#         1) **删除**用不到的组件：
#              dnf / rpm              （包管理器，运行期不需要 —— 根本没装）
#              unbound-libs           （只有 rpm -> gnupg2 -> gnutls 需要 —— 没装）
#              glibc-all-langpacks    （麒麟 glibc-common 已提供 glibc-langpack —— 没装）
#              python3 / krb5-libs    （**会被传递依赖拖进来**：麒麟 openssl-libs
#                                      要求 crypto-policies，而 crypto-policies 的
#                                      requires 里有 /usr/bin/python3；
#                                      python3 又经 libnsl2 + libtirpc 拉进 krb5-libs。
#                                      → 装完后用 rpm -e --nodeps 精确删掉这一串：
#                                        python* / krb5-libs / libtirpc / libnsl2）
#         2) **升级**留在运行期使用的组件 —— 麒麟 V10 SP3 源里没有更高
#            版本，改用 Fedora 44 的同名 RPM 直接覆盖安装（rpm -U 会同时
#            更新 rpmdb 记录）：
#              glibc        2.28    -> 2.43     （扫描要求 >= 2.42）
#              glibc-common 2.28    -> 2.43     （扫描要求 >= 2.39）
#              openssl-libs 1.1.1f  -> 3.5.5    （扫描要求 [3.5.5,3.6.0)）
#            兼容性依据（都实测过）：
#              * 文件布局与麒麟的 usrmerge 一致（/usr/lib64/libc.so.6、
#                /usr/lib/ld-linux-aarch64.so.1），覆盖后路径不变；
#              * Fedora 的 libssl.so.3 只要求 GLIBC_2.17 符号
#                （readelf -V 实测），麒麟的老二进制照样能加载它；
#              * 依赖用 --nodeps 绕过：Fedora 的 requires 里有
#                filesystem(unmerged-sbin-symlinks) 这类麒麟没有的 capability。
#       注意：runtime 镜像里**没有 rpm 命令**（rpm 本身链 libcrypto.so.1.1，
#       升级到 OpenSSL 3 后就跑不动了，且运行期用不到）。最终包清单写在
#       /usr/share/kylin-packages.txt，/var/lib/rpm/Packages（bdb）也保留，
#       供安全扫描器读取。
# ============================================================================
#
# ============================================================================
# !!! 引导镜像的硬性要求：rpmdb 后端必须与麒麟一致 !!!
#
# 麒麟 V10 SP3 的 rpm 4.15.1 在 /usr/lib/rpm/macros 里写死（实测 RPM 内容）：
#     %_dbpath     %{_var}/lib/rpm   ->  /var/lib/rpm
#     %_db_backend bdb               ->  Berkeley DB
#
# 引导容器的 rpm 决定了 rootfs 里 rpmdb 的**格式和路径**。如果引导镜像的 rpm
# 用 sqlite / ndb 后端，产出的 rootfs 里就是 /usr/lib/sysimage/rpm/rpmdb.sqlite
# 之类，**麒麟自己的 rpm 完全读不出来** —— 表现是导入后
# `rpm -q glibc` 报 "package glibc is not installed"（exit 5），
# 后续在镜像里 `dnf install` 也会把已装的包当成没装。
#
# 实测各 openEuler 版本的 rpm 后端（读各自 RPM 的 macros）：
#     openEuler 20.03-LTS  rpm 4.15.1   %_db_backend bdb     ✅ 可用
#     openEuler 22.03-LTS  rpm 4.17.0   %_db_backend ndb     ❌
#     openEuler 24.03-LTS  rpm 4.19.x   sqlite（已移除 bdb） ❌
#
# 所以默认引导镜像用 openEuler 20.03-LTS 系列，并在容器内做前置校验 ——
# 后端不对就立刻失败并给出可操作的提示，而不是产出一个坏镜像再在事后迷路。
# ============================================================================
set -euo pipefail

ARCH="${ARCH:-aarch64}"
IMAGE="${IMAGE:-funasr-kylin-base:10-sp3}"
BOOTSTRAP="${BOOTSTRAP:-}"
REPO_ROOT="${REPO_ROOT:-https://update.cs2c.com.cn/NS/V10/V10SP3/os/adv/lic}"
RELEASEVER="10-SP3"
PACKAGE_SET="${PACKAGE_SET:-builder}"
FEDORA_RPM_DIR="${FEDORA_RPM_DIR:-}"

# 覆盖用的 Fedora 44 RPM（版本号写死，便于审计；换版本时改这三行即可）。
FEDORA_GLIBC_RPM="${FEDORA_GLIBC_RPM:-glibc-2.43-2.fc44.aarch64.rpm}"
FEDORA_GLIBC_COMMON_RPM="${FEDORA_GLIBC_COMMON_RPM:-glibc-common-2.43-2.fc44.aarch64.rpm}"
FEDORA_OPENSSL_RPM="${FEDORA_OPENSSL_RPM:-openssl-libs-3.5.5-1.fc44.aarch64.rpm}"

# 引导镜像候选：全部是 rpm 4.15.1 + %_db_backend bdb + %_dbpath /var/lib/rpm。
# 按顺序挑第一个能拉下来的；显式设置 BOOTSTRAP 时不启用候选列表。
BOOTSTRAP_CANDIDATES=(
  openeuler/openeuler:20.03-lts
  openeuler/openeuler:20.03-lts-sp1
  openeuler/openeuler:20.03-lts-sp2
  openeuler/openeuler:20.03-lts-sp3
  openeuler/openeuler:20.03-lts-sp4
)

case "$ARCH" in
  aarch64|x86_64|loongarch64) ;;
  *) echo "错误: ARCH 只能是 aarch64 / x86_64 / loongarch64（当前: $ARCH）" >&2; exit 1 ;;
esac

case "$PACKAGE_SET" in
  builder|runtime) ;;
  *) echo "错误: PACKAGE_SET 只能是 builder / runtime（当前: $PACKAGE_SET）" >&2; exit 1 ;;
esac

if [ "$PACKAGE_SET" = "runtime" ]; then
  if [ -z "$FEDORA_RPM_DIR" ]; then
    echo "错误: PACKAGE_SET=runtime 需要 FEDORA_RPM_DIR（放 Fedora 44 三个 rpm 的目录）" >&2
    exit 1
  fi
  if [ ! -d "$FEDORA_RPM_DIR" ]; then
    echo "错误: FEDORA_RPM_DIR 不存在: $FEDORA_RPM_DIR" >&2
    exit 1
  fi
  # 转成绝对路径 —— docker -v 只接受绝对路径
  FEDORA_RPM_DIR="$(cd "$FEDORA_RPM_DIR" && pwd)"
  for f in "$FEDORA_GLIBC_RPM" "$FEDORA_GLIBC_COMMON_RPM" "$FEDORA_OPENSSL_RPM"; do
    if [ ! -f "$FEDORA_RPM_DIR/$f" ]; then
      echo "错误: FEDORA_RPM_DIR 里缺少 $f" >&2
      echo "      目录内容：" >&2
      ls -1 "$FEDORA_RPM_DIR" >&2 || true
      exit 1
    fi
  done
fi

echo "==> 构建参数"
echo "    ARCH        = $ARCH"
echo "    IMAGE       = $IMAGE"
echo "    PACKAGE_SET = $PACKAGE_SET"
echo "    源          = $REPO_ROOT/{base,updates}/$ARCH"
if [ "$PACKAGE_SET" = "runtime" ]; then
  echo "    Fedora 覆盖 = $FEDORA_RPM_DIR"
  echo "                  - $FEDORA_GLIBC_RPM"
  echo "                  - $FEDORA_GLIBC_COMMON_RPM"
  echo "                  - $FEDORA_OPENSSL_RPM"
fi

if [ -z "$BOOTSTRAP" ]; then
  echo "==> 选择引导镜像（要求 rpm 4.15.1 + %_db_backend=bdb + %_dbpath=/var/lib/rpm）"
  for cand in "${BOOTSTRAP_CANDIDATES[@]}"; do
    if docker pull "$cand" >/dev/null 2>&1; then
      BOOTSTRAP="$cand"
      echo "    选用 $BOOTSTRAP"
      break
    fi
    echo "    跳过（拉取失败）: $cand"
  done
  if [ -z "$BOOTSTRAP" ]; then
    echo "错误: 没有一个候选引导镜像可用" >&2
    echo "      可手动指定，例如 BOOTSTRAP=rockylinux:8（rpm 4.14，同样是 bdb）" >&2
    exit 1
  fi
else
  echo "    BOOTSTRAP = $BOOTSTRAP（由环境变量指定）"
fi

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
# 运行期基座要把 Fedora 的 rpm 挂进引导容器（只读）。
DOCKER_ARGS=(--rm)
if [ "$PACKAGE_SET" = "runtime" ]; then
  DOCKER_ARGS+=(-v "$FEDORA_RPM_DIR:/fedora:ro")
fi

docker run "${DOCKER_ARGS[@]}" \
  "$BOOTSTRAP" \
  bash -euxo pipefail -c '
    REPO_ROOT="$1"; ARCH="$2"; RELEASEVER="$3"
    PACKAGE_SET="$4"; GLIBC_RPM="$5"; GLIBC_COMMON_RPM="$6"; OPENSSL_RPM="$7"
    # stdout（fd 1）必须**只**留给最后的 tar 流。
    # 正确做法：所有日志逐条用 >&2 重定向。

    mkdir -p /out

    # ---------------------------------------------------------------------
    # 前置校验：引导容器的 rpmdb 后端必须与麒麟一致
    #
    # 麒麟 rpm 4.15.1 期望 %_db_backend=bdb + %_dbpath=/var/lib/rpm。
    # 引导容器的 rpm 决定 rootfs 里 rpmdb 的格式与路径 —— 后端不对的话，
    # 产出的 rootfs 麒麟自己的 rpm 读不出来（`rpm -q` 全部报未安装）。
    # 在这里立刻失败，比导出一个坏镜像再在事后校验里迷路要好。
    # ---------------------------------------------------------------------
    BE="$(rpm --eval "%{_db_backend}" 2>/dev/null || true)"
    BP="$(rpm --eval "%{_dbpath}" 2>/dev/null || true)"
    echo "==> 引导容器: $(rpm --version 2>/dev/null || echo "rpm 不可用")" >&2
    echo "    %_db_backend = ${BE:-<取不到>}" >&2
    echo "    %_dbpath     = ${BP:-<取不到>}" >&2
    if [ "$BE" != "bdb" ] || [ "$BP" != "/var/lib/rpm" ]; then
      echo "错误: 引导镜像的 rpmdb 后端与麒麟不兼容" >&2
      echo "      麒麟 rpm 4.15.1 期望 %_db_backend=bdb + %_dbpath=/var/lib/rpm" >&2
      echo "      当前引导镜像是 %_db_backend=${BE:-?} %_dbpath=${BP:-?}" >&2
      echo "      请改用 BOOTSTRAP=openeuler/openeuler:20.03-lts" >&2
      exit 1
    fi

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
    #   第一批：dnf + bash + coreutils + 官方 GPG key + kylin-repos ——
    #           让 rootfs 里先有可用的 shell 和包管理器，后续事务的 %post
    #           脚本才能正常执行；同时把官方 repo 文件和公钥装进来。
    #   第二批：其余全部依赖。
    #
    # kylin-repos 会往 /out/etc/yum.repos.d/ 里装一个官方 repo 文件
    # （aarch64 上叫 kylin_aarch64.repo，x86_64 上叫 kylin_x86_64.repo），
    # 定义了 ks10-adv-os / ks10-adv-updates / ks10-adv-addons 三个源。
    # 显式列出它，保证成品镜像里一定有官方源配置。
    if [ "$PACKAGE_SET" = "runtime" ]; then
      # ---------------------------------------------------------------
      # runtime：只装运行期真正用到的包（闭包约 79 个，之后还会 rpm -e 掉 6 个）
      #
      # 故意**不写进 install 列表**的（都在安全扫描的问题清单里，运行期用不到）：
      #   dnf / rpm              —— 包管理器，运行期不需要
      #   unbound-libs           —— 只有 rpm -> gnupg2 -> gnutls 需要
      #   glibc-all-langpacks    —— 麒麟的 glibc-common 已提供 glibc-langpack
      #   gnupg2 / gnutls / curl / libcurl 等间接依赖同样不会进来
      #
      # 但 python3 / krb5-libs **仍会被传递依赖拖进来**（CI 实测）：
      # 麒麟 openssl-libs 强制 requires crypto-policies，而 crypto-policies 的
      # requires 里有 /usr/bin/python3；python3 又 requires libnsl2 + libtirpc，
      # libtirpc requires krb5-libs。所以装完之后做一次精确卸载（见下方
      # 「精确删除被传递依赖拖进来的组件」）。
      # ---------------------------------------------------------------
      # 第一批：让 rootfs 里先有 shell + 官方 GPG 公钥 + 官方 repo 文件，
      # 后续事务的 %post 才有东西可用（与 builder 模式同理）。
      dnf "${dnf_opts[@]}" install -y bash coreutils kylin-gpg-keys kylin-repos >&2

      dnf "${dnf_opts[@]}" install -y \
            kylin-release \
            bash \
            coreutils \
            grep \
            sed \
            gzip \
            tar \
            filesystem \
            setup \
            basesystem \
            glibc \
            glibc-common \
            libstdc++ \
            libgcc \
            openssl-libs \
            ca-certificates \
            alsa-lib \
            tzdata >&2
    else
      dnf "${dnf_opts[@]}" install -y dnf bash coreutils kylin-gpg-keys kylin-repos >&2

      dnf "${dnf_opts[@]}" install -y \
            kylin-release \
            kylin-repos \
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
    fi

    # ---------------------------------------------------------------------
    # runtime：精确删除被「传递依赖」拖进来的问题组件
    #
    # 实测（CI 第一次跑 runtime 基座时暴露的）：虽然我们没有把 python3 /
    # krb5-libs 写进任何 install 列表，它们还是被拉进来了 —— **文件依赖**
    # 也算 requires，所以我们没搜到的那条链是这样的：
    #     openssl-libs（麒麟版，强制 requires）-> crypto-policies
    #     crypto-policies --requires--> /usr/bin/python3      ← 元凶
    #     python3 --requires--> libnsl2 + libtirpc
    #     libtirpc --requires--> krb5-libs（libkrb5.so.3 等）
    # python3 和 krb5-libs 都在安全扫描的问题清单里，运行期也都用不到，
    # 所以装完之后用 rpm -e 精确卸掉这一整串：
    #   python* / krb5-libs / libtirpc / libnsl2
    #
    # 为什么 --nodeps：
    #   crypto-policies 的 requires 里仍写着 /usr/bin/python3，
    #   不做依赖检查才删得掉。它只是个配置文件包，删 python3 不影响它已经
    #   装好的 /etc/crypto-policies/**（openssl 3 仍会读这些策略）。
    #   libnsl2 只被 python3 / pam / samba 需要 —— 在我们这套最小集里都是
    #   要删的（pam 根本没装），所以它也是孤儿。
    #
    # 为什么 --noscripts：这几个都是纯文件包，脚本无需执行（也避免脚本
    # 自己去调 /usr/bin/python3 —— 删到一半 python 没了会报错）。
    #
    # 放在 Fedora 覆盖之前只是为了让流程「装完就清」，顺序不影响结果。
    # ---------------------------------------------------------------------
    if [ "$PACKAGE_SET" = "runtime" ]; then
      REMOVE_LIST="$(rpm --root=/out -qa --qf "%{NAME}\n" \
        | grep -E "^(python|krb5-libs$|libtirpc$|libnsl2$)" | sort -u || true)"
      if [ -n "$REMOVE_LIST" ]; then
        echo "==> 精确删除被传递依赖拖进来的组件：" >&2
        printf "    %s\n" $REMOVE_LIST >&2
        rpm --root=/out -e --noscripts --nodeps $REMOVE_LIST >&2
      fi
      echo "==> 删除后仍残留的 python / krb5-libs / libtirpc / libnsl2：" >&2
      (rpm --root=/out -qa --qf "%{NAME}\n" \
        | grep -E "^(python|krb5-libs$|libtirpc$|libnsl2$)" >&2) \
        || echo "    (无)" >&2
    fi

    # ---------------------------------------------------------------------
    # runtime：用 Fedora 44 的 RPM 覆盖升级 glibc / glibc-common / openssl-libs
    #
    # 麒麟 V10 SP3 的 base + updates 两个通道里，这几个包已经是最新的了
    # （实测过全部元数据），只能从别的发行版取。选 Fedora 44 是因为它同时
    # 满足 7 个扫描发现里的全部版本区间：
    #     glibc        2.43   >= 2.42
    #     glibc-common 2.43   >= 2.39
    #     openssl-libs 3.5.5  落在 [3.5.5,3.6.0)
    # （Fedora 43 的 openssl 是 3.5.1，低于门槛；45 是 4.0.3，太激进。）
    #
    # rpm -U 走的是引导容器自带的 rpm 4.15.1（bdb 后端，与麒麟一致），
    # 所以 rpmdb 的格式/路径不变，只是记录被更新成新版本。
    # --nodeps 是必须的：Fedora 的 requires 里有 filesystem(unmerged-sbin-
    # symlinks) 这类麒麟没有的 capability，而麒麟是 usrmerge 布局，
    # 实际文件路径完全对得上（/usr/lib64/libc.so.6、/usr/lib/ld-*.so.1）。
    # --oldpackage **也必须有**：麒麟的 openssl-libs 带 epoch 1
    # （1:1.1.1f-15.p37.ky10），Fedora 的 epoch 是 0（3.5.5-1.fc44）——
    # 不写这个开关 rpm 会认为 "3.5.5 比 1:1.1.1f 旧"，直接拒绝安装。
    # ---------------------------------------------------------------------
    if [ "$PACKAGE_SET" = "runtime" ]; then
      echo "==> Fedora 44 覆盖安装 glibc / glibc-common / openssl-libs" >&2
      echo "    ${GLIBC_RPM} -> ${GLIBC_COMMON_RPM} + ${OPENSSL_RPM}" >&2

      # 麒麟的 glibc 包带 /etc/nsswitch.conf，Fedora 的 glibc 不带 ——
      # rpm -U 会把前者删掉。丢了它 glibc 会退回 files dns 默认值（能用），
      # 但没必要丢配置，先备份再还原。
      if [ -f /out/etc/nsswitch.conf ]; then
        cp -a /out/etc/nsswitch.conf /tmp/nsswitch.conf.keep
      fi

      rpm --root=/out -U --oldpackage --nodeps --replacefiles --noscripts --nosignature \
        "/fedora/${GLIBC_RPM}" "/fedora/${GLIBC_COMMON_RPM}" "/fedora/${OPENSSL_RPM}" >&2

      if [ -f /tmp/nsswitch.conf.keep ]; then
        cp -a /tmp/nsswitch.conf.keep /out/etc/nsswitch.conf
      fi
      rm -f /tmp/nsswitch.conf.keep

      # 用**新** glibc 的 ldconfig 重建 /etc/ld.so.cache，
      # 否则缓存里还是指向 libc-2.28.so 的旧路径。
      LDCONFIG_REL=""
      for c in /usr/bin/ldconfig /usr/sbin/ldconfig; do
        if [ -x "/out${c}" ]; then LDCONFIG_REL="$c"; break; fi
      done
      if [ -z "$LDCONFIG_REL" ]; then
        echo "错误: rootfs 里找不到 ldconfig，无法重建 ld.so.cache" >&2
        exit 1
      fi
      echo "==> 重建 ld.so.cache: chroot /out ${LDCONFIG_REL}" >&2
      chroot /out "$LDCONFIG_REL" >&2

      echo "==> 覆盖后的 glibc / OpenSSL（chroot 内实测）" >&2
      # 注意：**不要**用 `| head -1` —— 本脚本是 `set -euo pipefail`，
      # ldd --version 输出多行，head 读一行就关管道，ldd 收到 SIGPIPE（141），
      # pipefail 会判定整条管道失败并中止脚本（CI 上实测挂了）。
      # sed 会读完全部输入，不会触发 SIGPIPE。
      chroot /out /usr/bin/ldd --version 2>&1 | sed -n 1p >&2
      ls -l /out/usr/lib64/libssl.so.3* /out/usr/lib64/libcrypto.so.3* >&2
    fi

    # dnf --installroot 会把宿主 /etc/resolv.conf 之类的痕迹留在 rootfs 里，
    # 这里清干净，让导出的 rootfs 只含麒麟自己的内容。
    rm -f /out/etc/resolv.conf /out/etc/host.conf
    # 清掉 dnf 的元数据缓存（可达数百 MB），否则会白白撑大镜像
    rm -rf /out/var/cache/dnf
    rm -rf /out/var/log/* /out/tmp/* /out/var/tmp/* || true

    # ---------------------------------------------------------------------
    # 成品镜像的源配置收敛
    #
    # 构建期我们用的是自己写的 kylin.repo（gpgcheck=0，因为 key 当时还没
    # 装进来，无法自举）。成品镜像里应该只保留**官方**的 repo 文件 ——
    # 它的 gpgcheck=1，而官方公钥已经随 kylin-gpg-keys 装进来了。
    # 这样交付出去的镜像在任何有网环境里做 dnf 安装都是带签名校验的，
    # 满足信创的供应链完整性要求。
    #
    # 只删我们自己的那一个文件名，不动官方文件（官方文件名带架构，
    # aarch64 是 kylin_aarch64.repo，x86_64 是 kylin_x86_64.repo）。
    # ---------------------------------------------------------------------
    rm -f /out/etc/yum.repos.d/kylin.repo

    echo "==> 校验官方源与 GPG 公钥" >&2
    if [ ! -f /out/etc/pki/rpm-gpg/RPM-GPG-KEY-kylin ]; then
      echo "错误: 成品镜像里没有官方 GPG 公钥（kylin-gpg-keys 没装上？）" >&2
      exit 1
    fi
    if ! ls /out/etc/yum.repos.d/*.repo >/dev/null 2>&1; then
      echo "错误: 成品镜像里没有麒麟官方 repo 文件（kylin-repos 没装上？）" >&2
      exit 1
    fi
    ls -1 /out/etc/yum.repos.d/ >&2
    echo "--- 官方 repo 内容 ---" >&2
    cat /out/etc/yum.repos.d/*.repo >&2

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

    # ---------------------------------------------------------------------
    # 校验 rpmdb 的格式/路径与**麒麟自己的** rpm 期望一致（最关键的一条）
    #
    # 直接读 rootfs 里麒麟 rpm 的 macros，按它期望的后端核对 db 文件：
    #     bdb    -> <dbpath>/Packages
    #     ndb    -> <dbpath>/Packages.db
    #     sqlite -> <dbpath>/rpmdb.sqlite
    # 麒麟是 bdb；引导容器若用别的后端，这里必然对不上，立即失败。
    #
    # 注意 sed 的正则要写成 `[[:space:]]\+`（至少一个空白）—— 否则
    # `%_dbpath_rebuild` 这一行也会被 `^%_dbpath` 误匹配。
    # ---------------------------------------------------------------------
    if [ "$PACKAGE_SET" = "runtime" ]; then
      # runtime 模式里**没有 rpm 包**（运行期用不到，且 rpm 自身链
      # libcrypto.so.1.1，升级到 OpenSSL 3 后就跑不动了），因此
      # /out/usr/lib/rpm/macros 不存在，读不出 %_db_backend。
      # 这里退一步只校验 bdb 的库文件还在 —— 安全扫描器读的就是它。
      if [ ! -f /out/var/lib/rpm/Packages ]; then
        echo "错误: runtime rootfs 里没有 /var/lib/rpm/Packages（rpmdb 缺失）" >&2
        ls -la /out/var/lib/rpm >&2 || true
        exit 1
      fi
      echo "    OK: /out/var/lib/rpm/Packages 存在（bdb，供安全扫描读取）" >&2
    else
      echo "==> 校验 rpmdb 格式与麒麟 rpm 的期望一致" >&2
      KY_BE="$(sed -n "s/^%_db_backend[[:space:]]\+//p" /out/usr/lib/rpm/macros 2>/dev/null | tail -1)"
      KY_BP="$(sed -n "s/^%_dbpath[[:space:]]\+//p" /out/usr/lib/rpm/macros 2>/dev/null | tail -1)"
      KY_BP="$(printf "%s" "$KY_BP" | sed "s|%{_var}|/var|g")"
      echo "    麒麟 rpm 期望: %_db_backend=${KY_BE:-?}  %_dbpath=${KY_BP:-?}" >&2
      case "${KY_BE}" in
        bdb)    KY_WANT="${KY_BP}/Packages";     KY_FORBID="${KY_BP}/rpmdb.sqlite" ;;
        ndb)    KY_WANT="${KY_BP}/Packages.db";  KY_FORBID="" ;;
        sqlite) KY_WANT="${KY_BP}/rpmdb.sqlite"; KY_FORBID="" ;;
        *) echo "错误: 读不出麒麟的 %_db_backend（当前值: ${KY_BE:-空}）" >&2; exit 1 ;;
      esac
      if [ ! -f "/out${KY_WANT}" ]; then
        echo "错误: rootfs 里没有麒麟期望的 rpmdb 文件 /out${KY_WANT}" >&2
        echo "      实际 dbpath 内容：" >&2
        ls -la "/out${KY_BP}" >&2 || echo "      （/out${KY_BP} 不存在）" >&2
        exit 1
      fi
      echo "    OK: /out${KY_WANT} 存在" >&2
      if [ -n "$KY_FORBID" ] && [ -f "/out${KY_FORBID}" ]; then
        echo "错误: rootfs 里存在与麒麟不兼容的 rpmdb 文件 /out${KY_FORBID}" >&2
        exit 1
      fi
    fi

    echo "==> rootfs 中的关键包：" >&2
    rpm --root=/out -qa | sort | grep -E "^(glibc|gcc|libstdc|openssl-libs|kylin-release|kylin-gpg-keys|kylin-repos|bash|coreutils|rpm|dnf|alsa-lib)-" >&2 || true

    # ---------------------------------------------------------------------
    # 把最终包清单写进镜像
    #
    # runtime 镜像里没有 rpm 命令，CI 的冒烟测试、交付方审计、SBOM 都靠这份
    # 清单（每行 NAME-VERSION-RELEASE.ARCH）。引导容器里的 rpm 可以直接读
    # /out 的 rpmdb，所以这里不受影响。
    # ---------------------------------------------------------------------
    mkdir -p /out/usr/share
    rpm --root=/out -qa --qf "%{NAME}-%{VERSION}-%{RELEASE}.%{ARCH}\n" > /out/usr/share/kylin-packages.txt
    echo "==> 包清单已写入 /usr/share/kylin-packages.txt（$(wc -l < /out/usr/share/kylin-packages.txt) 行）" >&2

    # --- 把 rootfs 打成 tar 流输出 ---
    #
    # 引导镜像 openEuler 20.03 是最小镜像，**没有 tar**（24.03 有，20.03 没有），
    # 而 20.03 又是唯一 rpmdb 后端与麒麟兼容的引导镜像，不能换。
    # 所以这里不依赖引导镜像自带 tar：优先用它的；没有就 chroot 进 rootfs，
    # 让**麒麟自己的** tar（我们显式装进 rootfs 的 /usr/bin/tar）来打包 ——
    # 它的依赖（libacl.so.1 + libc.so.6 GLIBC_2.28）随 dnf install tar 自动带入，
    # 不需要网络，也不依赖引导镜像里有什么。
    echo "==> 输出 rootfs tar 流" >&2
    if command -v tar >/dev/null 2>&1; then
      echo "    使用引导容器自带的 tar" >&2
      cd /out
      tar --numeric-owner --owner=0 --group=0 -cf - .
    else
      echo "    引导容器没有 tar，改用 rootfs 内麒麟自带的 tar（chroot 执行）" >&2
      if [ ! -x /out/usr/bin/tar ]; then
        echo "错误: rootfs 里没有可执行的 /usr/bin/tar，无法打包" >&2
        exit 1
      fi
      if ! command -v chroot >/dev/null 2>&1; then
        echo "错误: 引导容器既没有 tar 也没有 chroot，无法打包" >&2
        exit 1
      fi
      # chroot 后 / 就是 /out；-C / . 表示打包 chroot 内的全部内容。
      chroot /out /usr/bin/tar --numeric-owner --owner=0 --group=0 -cf - -C / .
    fi
  ' _ "$REPO_ROOT" "$ARCH" "$RELEASEVER" \
      "$PACKAGE_SET" "$FEDORA_GLIBC_RPM" "$FEDORA_GLIBC_COMMON_RPM" "$FEDORA_OPENSSL_RPM" \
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
if [ "$PACKAGE_SET" = "runtime" ]; then
  # runtime 镜像里**没有 rpm**，所以校验全部走文件与 chroot 实测。
  docker run --rm "$IMAGE" /bin/sh -c '
    set -e
    echo "--- /etc/os-release ---"
    cat /etc/os-release
    echo "--- glibc 版本（应为 2.43）---"
    ldd --version | sed -n 1p
    echo "--- OpenSSL 3 共享库 ---"
    ls -l /usr/lib64/libssl.so.3* /usr/lib64/libcrypto.so.3*
    if [ -e /usr/lib64/libssl.so.1.1 ] || [ -e /usr/lib64/libcrypto.so.1.1 ]; then
      echo "错误: 镜像里仍残留 OpenSSL 1.1 共享库" >&2
      exit 1
    fi
    echo "--- /bin/bash 可用性 ---"
    /bin/bash -c "echo bash ok"
    echo "--- 包清单（/usr/share/kylin-packages.txt）---"
    head -5 /usr/share/kylin-packages.txt
    echo "    ... 共 $(wc -l < /usr/share/kylin-packages.txt) 个包"
    echo "--- 关键包 ---"
    grep -E "^(glibc|glibc-common|openssl-libs|libstdc\+\+|libgcc|kylin-release|alsa-lib)-" \
      /usr/share/kylin-packages.txt
    echo "--- 已删除的组件（应为空）---"
    # 注意 python 要用前缀匹配：包名有 python3 / python-setuptools /
    # python-pip-wheel 多种形态，写成 ^python- 会漏掉 python3。
    grep -E "^(python|dnf|rpm|unbound-libs|krb5-libs|glibc-all-langpacks|libtirpc|libnsl2)" \
      /usr/share/kylin-packages.txt && {
      echo "错误: 仍有应删除的组件留在镜像里" >&2; exit 1; } || echo "    (无)"
    echo "--- 官方 repo 文件与 GPG key ---"
    ls -1 /etc/yum.repos.d/ 2>/dev/null || true
    ls -1 /etc/pki/rpm-gpg/ 2>/dev/null || true
  '
else
  docker run --rm "$IMAGE" /bin/sh -c '
    set -e
    echo "--- /etc/os-release ---"
    cat /etc/os-release
    echo "--- rpmdb ---"
    echo "    rpm      = $(rpm --version)"
    echo "    backend  = $(rpm --eval "%{_db_backend}")"
    echo "    dbpath   = $(rpm --eval "%{_dbpath}")"
    ls -la "$(rpm --eval "%{_dbpath}")" 2>/dev/null | head -20 || true
    echo "--- 关键包 ---"
    if ! rpm -q glibc libstdc++ openssl-libs kylin-release kylin-gpg-keys; then
      echo >&2
      echo "错误: 镜像里的 rpmdb 读不出已安装的包。" >&2
      echo "      多半是引导镜像的 rpmdb 后端与麒麟 rpm 4.15.1 不兼容" >&2
      echo "      （麒麟要求 %_db_backend=bdb + %_dbpath=/var/lib/rpm）。" >&2
      echo "      请确认 BOOTSTRAP 用的是 openEuler 20.03-LTS 系列。" >&2
      exit 1
    fi
    echo "--- glibc 版本 ---"
    ldd --version | sed -n 1p
    echo "--- /bin/bash 可用性 ---"
    /bin/bash -c "echo bash ok"
    echo "--- 官方 repo 文件与 GPG key ---"
    ls -1 /etc/yum.repos.d/ 2>/dev/null || true
    ls -1 /etc/pki/rpm-gpg/ 2>/dev/null || true
  '
fi

echo
echo "✅ 完成。基础镜像：$IMAGE（PACKAGE_SET=$PACKAGE_SET）"
echo "   下一步可以构建应用镜像："
echo "     docker build -f src/websocket/docker/Dockerfile.kylin \\"
echo "       --build-arg BASE_IMAGE=$IMAGE \\"
echo "       -t funasr-wss-kylin:arm64 <构建上下文>"
