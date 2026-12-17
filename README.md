# funasr-cpp-online

---

# 1、本地构建-amd
> 适合：自己改源码、本地调试、没有 GHCR 权限的场景

## 编译流程
```bash
cd funasr-cpp-online/src/websocket
rm -r build
mkdir build
cd build
cmake  -DCMAKE_BUILD_TYPE=release .. -DONNXRUNTIME_DIR=/mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/onnxruntime-linux-x64-1.14.0 -DFFMPEG_DIR=/mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/ffmpeg-master-latest-linux64-gpl-shared
make -j 16
```

## 打包流程
```bash
cd /mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/src/websocket/docker
./build.sh
```

## load
```bash
docker load -i funasr-websocket-server.tar
```

## docker 启动流程
```bash
docker run -d \
    -p 10095:10095 \
    --name funasr-wss-amd64 \
    -v /mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/models:/home/funasr/models \
    funasr-websocket-server:latest \
    /workspace/funasr-wss-server-2pass \
    --download-model-dir /home/funasr/models \
    --model-dir damo/speech_paraformer-large-vad-punc_asr_nat-zh-cn-16k-common-vocab8404-onnx \
    --online-model-dir damo/speech_paraformer-large_asr_nat-zh-cn-16k-common-vocab8404-online-onnx \
    --vad-dir damo/speech_fsmn_vad_zh-cn-16k-common-onnx \
    --punc-dir damo/punc_ct-transformer_zh-cn-common-vad_realtime-vocab272727-onnx \
    --itn-dir thuduj12/fst_itn_zh \
    --lm-dir damo/speech_ngram_lm_zh-cn-ai-wesp-fst \
    --port 10095
```

## 查看日志
```bash
docker logs -f funasr-wss-amd64
```

## 停止
```bash
docker stop funasr-wss-amd64
```

## 删除容器
```bash
docker rm funasr-wss-amd64
```

## 打包tar包
```bash
docker save -o funasr-websocket-server.tar funasr-websocket-server:latest
```

---

# 2、远端构建-amd64
> 适合：只想要可用的镜像、不改源码、走标准流程
> 镜像由 GitHub Actions 在 CI 里自动编译并推送到 GHCR

## 拉取镜像
```bash
docker pull ghcr.io/dio-del/funasr-wss:amd64-latest
```

## 改成本地固定 tag（防止 latest 漂移）
```bash
docker tag ghcr.io/dio-del/funasr-wss:amd64-latest funasr-amd64-20261116-djh:latest
```

## 删除远程 tag（保留本地改名后的）
```bash
docker rmi ghcr.io/dio-del/funasr-wss:amd64-latest
```

## docker 启动流程
```bash
docker run -d \
    -p 10095:10095 \
    --name funasr-wss-amd64 \
    -v /mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/models:/home/funasr/models \
    funasr-amd64-20261116-djh:latest \
    /workspace/funasr-wss-server-2pass \
    --download-model-dir /home/funasr/models \
    --model-dir damo/speech_paraformer-large-vad-punc_asr_nat-zh-cn-16k-common-vocab8404-onnx \
    --online-model-dir damo/speech_paraformer-large_asr_nat-zh-cn-16k-common-vocab8404-online-onnx \
    --vad-dir damo/speech_fsmn_vad_zh-cn-16k-common-onnx \
    --punc-dir damo/punc_ct-transformer_zh-cn-common-vad_realtime-vocab272727-onnx \
    --itn-dir thuduj12/fst_itn_zh \
    --lm-dir damo/speech_ngram_lm_zh-cn-ai-wesp-fst \
    --port 10095
```

## 查看日志
```bash
docker logs -f funasr-wss-amd64
```

## 停止
```bash
docker stop funasr-wss-amd64
```

## 删除容器
```bash
docker rm funasr-wss-amd64
```

## 打包tar.gz包
```bash
docker save funasr-amd64-20260923-djh:latest | gzip > funasr-amd64-20260923-djh.tar.gz
```

---

# 3、远端构建-arm64
> 适合：只想要可用的镜像、不改源码、走标准流程
> 镜像由 GitHub Actions 在 CI 里自动编译并推送到 GHCR
> 本地用 QEMU 模拟运行，性能较差

## 拉取镜像
```bash
docker pull ghcr.io/dio-del/funasr-wss:arm64-latest --platform linux/arm64
```

## 改成本地固定 tag（防止 latest 漂移）
```bash
docker tag ghcr.io/dio-del/funasr-wss:arm64-latest funasr-arm64-20261116-djh:latest
```

## 删除远程 tag（保留本地改名后的）
```bash
docker rmi ghcr.io/dio-del/funasr-wss:arm64-latest
```

## docker 启动流程（arm64 镜像）
```bash
docker run -d \
    --platform linux/arm64 \
    -p 10095:10095 \
    --name funasr-wss-arm64 \
    -v /mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/models:/home/funasr/models \
    funasr-arm64-20260923-djh:latest \
    /workspace/funasr-wss-server-2pass \
    --download-model-dir /home/funasr/models \
    --model-dir damo/speech_paraformer-large-vad-punc_asr_nat-zh-cn-16k-common-vocab8404-onnx \
    --online-model-dir damo/speech_paraformer-large_asr_nat-zh-cn-16k-common-vocab8404-online-onnx \
    --vad-dir damo/speech_fsmn_vad_zh-cn-16k-common-onnx \
    --punc-dir damo/punc_ct-transformer_zh-cn-common-vad_realtime-vocab272727-onnx \
    --itn-dir thuduj12/fst_itn_zh \
    --lm-dir damo/speech_ngram_lm_zh-cn-ai-wesp-fst \
    --port 10095
```

## 查看日志
```bash
docker logs -f funasr-wss-arm64
```

## 停止
```bash
docker stop funasr-wss-arm64
```

## 删除容器
```bash
docker rm funasr-wss-arm64
```
## 打包tar.gz包
```bash
docker save funasr-arm64-20260923-djh:latest | gzip > funasr-arm64-20260923-djh.tar.gz
```

---

# 4、国产化镜像（银河麒麟 V10 SP3 / arm64）
> 适合：招标点名「银河麒麟」的信创交付场景
> 基座：银河麒麟高级服务器操作系统 V10 SP3
> 架构：aarch64（鲲鹏 / 飞腾）
> 镜像由 GitHub Actions 在 CI 里构建并推送到 GHCR，同时产出离线 tar 包
>
> **运行镜像里的关键组件版本**（已按安全扫描要求升级，见下「安全扫描整改」）：
> glibc **2.43**、glibc-common **2.43**、openssl-libs **3.5.5**（`libssl.so.3`）、
> libstdc++ 7.3.0（`GLIBCXX_3.4.24`）；镜像里**没有** dnf / rpm / python3 /
> krb5-libs / unbound-libs / glibc-all-langpacks（运行期用不到，未安装或装完即卸载）。
> 最终包清单固定写在镜像内的 `/usr/share/kylin-packages.txt`（约 73 个包）。

## 拉取镜像
```bash
docker pull ghcr.io/dio-del/funasr-wss:kylin-arm64-latest --platform linux/arm64
```

## 改成本地固定 tag（防止 latest 漂移）
```bash
docker tag ghcr.io/dio-del/funasr-wss:kylin-arm64-latest funasr-kylin-arm64-20261217-djh:latest
```

## docker 启动流程（麒麟 arm64 镜像）
```bash
docker run -d \
    --platform linux/arm64 \
    -p 10095:10095 \
    --name funasr-wss-kylin-arm64 \
    -v /mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/models:/home/funasr/models \
    funasr-kylin-arm64-20261217-djh:latest \
    /workspace/funasr-wss-server-2pass \
    --download-model-dir /home/funasr/models \
    --model-dir damo/speech_paraformer-large-vad-punc_asr_nat-zh-cn-16k-common-vocab8404-onnx \
    --online-model-dir damo/speech_paraformer-large_asr_nat-zh-cn-16k-common-vocab8404-online-onnx \
    --vad-dir damo/speech_fsmn_vad_zh-cn-16k-common-onnx \
    --punc-dir damo/punc_ct-transformer_zh-cn-common-vad_realtime-vocab272727-onnx \
    --itn-dir thuduj12/fst_itn_zh \
    --lm-dir damo/speech_ngram_lm_zh-cn-ai-wesp-fst \
    --port 10095
```

## 查看日志 / 停止 / 删除
```bash
docker logs -f funasr-wss-kylin-arm64
docker stop funasr-wss-kylin-arm64
docker rm funasr-wss-kylin-arm64
```

## 离线交付（客户内网无外网时）
CI 会同时产出 `funasr-wss-kylin-arm64.tar.gz` 作为 artifact，导入方式：
```bash
gunzip -c funasr-wss-kylin-arm64.tar.gz | docker load
```

## 本地构建（可选）
麒麟的容器镜像在 Docker Hub 返回 **403**（需华为云账号授权），但**官方 yum 源是公开的**。
仓库里提供了从官方源自建基础镜像的脚本（分 `builder` / `runtime` 两种包集合）：

```bash
# 0) 取 Fedora 44 的覆盖包（阿里云镜像）—— runtime 模式需要
mkdir -p fedora-rpms
B=https://mirrors.aliyun.com/fedora/releases/44/Everything/aarch64/os/Packages
for p in g/glibc-2.43-2.fc44.aarch64.rpm \
         g/glibc-common-2.43-2.fc44.aarch64.rpm \
         o/openssl-libs-3.5.5-1.fc44.aarch64.rpm; do
  curl -fsSL --retry 3 "$B/$p" -o "fedora-rpms/$(basename $p)"
done

# 1) 编译基座（带 dnf/gcc，只在 CI 里编译用，不交付）
ARCH=aarch64 PACKAGE_SET=builder IMAGE=funasr-kylin-builder:10-sp3 \
  bash src/websocket/docker/build-kylin-base.sh

# 2) 运行基座（精简 + 组件升级，交付用）
ARCH=aarch64 PACKAGE_SET=runtime FEDORA_RPM_DIR="$PWD/fedora-rpms" \
  IMAGE=funasr-kylin-base:10-sp3 \
  bash src/websocket/docker/build-kylin-base.sh

# 3) 构建应用镜像
docker build -f src/websocket/docker/Dockerfile.kylin \
  --build-arg BASE_IMAGE=funasr-kylin-base:10-sp3 \
  -t funasr-wss-kylin:arm64 <构建上下文>
```

若贵方已有授权的麒麟基础镜像，直接 `--build-arg BASE_IMAGE=<你们的镜像>` 即可，无需改 Dockerfile。

脚本内部做的事：引导容器（公开的 openEuler，仅用来跑 dnf）+ `dnf --installroot` 把麒麟的包装进容器内的 `/out` → 打成 tar 流 → 校验完整性 → `docker import` 成镜像。因为 `--installroot` 与引导容器文件系统隔离，**装进 rootfs 的都是麒麟自己的包**，引导容器是哪个发行版不影响结果。
> **引导镜像的硬性要求**：引导容器的 rpm 决定了 rootfs 里 rpmdb 的格式，而麒麟的
> rpm 4.15.1 只认 `%_db_backend=bdb` + `%_dbpath=/var/lib/rpm`（Berkeley DB）。
> 实测 openEuler 24.03 是 sqlite、22.03 是 ndb，都不兼容；所以脚本默认用
> **openEuler 20.03-LTS**（rpm 4.15.1 + bdb，与麒麟同源同格式），并在容器内做前置
> 校验 + 导入前断言，后端不对会立刻失败并提示换引导镜像。
>
> 另外 openEuler 20.03 这个最小镜像里**没有 `tar`**，所以打包 rootfs 时脚本会
> 自动改用 `chroot` 让 rootfs 内**麒麟自己的** `/usr/bin/tar` 来打（它的依赖
> `libacl` + `glibc 2.28` 都随 `dnf install tar` 带入），不依赖引导镜像的内容。


> **关于签名校验**：成品镜像内置麒麟官方 repo 文件（`ks10-adv-os` /
> `ks10-adv-updates`，`gpgcheck=1`）与官方 GPG 公钥（`kylin-gpg-keys` 包提供，
> `/etc/pki/rpm-gpg/RPM-GPG-KEY-kylin`），因此在镜像内做 `dnf install` 时
> **包完整性校验是开启的**。构建期因为公钥尚未装入 installroot 无法自举，
> 暂时用 `gpgcheck=0`，构建完成后会自动收敛回官方源。

## 与 Ubuntu 版的差异说明
- **基础镜像需自建**：麒麟容器镜像受限访问，官方 yum 源公开可用，脚本用引导容器 + `dnf --installroot` 产出真正的麒麟 V10 SP3 rootfs。
- **二进制必须在麒麟内编译**：Ubuntu 24.04 编出的二进制需要 `GLIBC_2.34` + `GLIBCXX_3.4.32`，麒麟（glibc 2.28 / libstdc++ 7.3.0）跑不了。CI 有 ABI 上限断言守着（`GLIBC_ <= 2.28`、`GLIBCXX_ <= 3.4.24`）。
- **OpenSSL 用 Fedora 44 的 3.5.5**（`libssl.so.3`）—— 麒麟 V10 SP3 源自带的 1.1.1f 达不到安全扫描要求（见下节），所以运行基座里用 Fedora 的同名 RPM 覆盖安装。**编译阶段则在 builder 里从源码编译同版本 OpenSSL 3.5.5**（`/opt/ssl3`，gcc 7.3 + glibc 2.28 自洽），通过 `-DOPENSSL_ROOT_DIR` 交给 CMake —— 二进制链的就是 `libssl.so.3`，且符号版本节点与运行镜像里 Fedora 那份 3.5.5 一致。之所以不用 Fedora 预编译的 .so：它带 `.relr.dyn` 段（麒麟 binutils 2.34 不认识），且依赖 `GLIBC_2.34/2.38` 符号（麒麟 builder 只有 glibc 2.28）。TLS 由 websocketpp 提供，兼容性已核实。
- **运行镜像不含任何编译工具链/开发包**：运行时依赖闭包约 73 个包，零 `gcc` / `make` / `*-devel`；CI 会扫描所有 `.so` 的 `ldd` 结果，出现 `not found` 即失败。
- 两条流水线互不影响：Ubuntu（amd64/arm64）、银河麒麟（arm64）。

## 安全扫描整改（7 个发现）

扫描器在**原镜像**上给出 7 个组件风险，麒麟 V10 SP3 的 base + updates 两个通道里这些包已经是最新的（实测过全部元数据），因此采取「**用不到的直接删、用得到的换版本**」：

| 包 | 原版本 | 处理 | 结果 |
|---|---|---|---|
| `unbound-libs` | 1.11.0-22.ky10 | **删除**（只被 `rpm → gnupg2 → gnutls` 需要 → 未安装） | 不存在 |
| `krb5-libs` | 1.18.2-23.p01.ky10 | **删除**（传递依赖拉入，装完 `rpm -e`） | 不存在 |
| `glibc-all-langpacks` | 2.28-88.p26.ky10 | **删除**（麒麟 `glibc-common` 已提供 `glibc-langpack` → 未安装） | 不存在 |
| `python3` | 3.7.9-44.se.01.p09.ky10 | **删除**（传递依赖拉入，装完 `rpm -e`） | 不存在 |
| `glibc` | 2.28-88.p26.ky10 | **升级** → Fedora 44 | 2.43（要求 ≥ 2.42） |
| `glibc-common` | 2.28-88.p26.ky10 | **升级** → Fedora 44 | 2.43（要求 ≥ 2.39） |
| `openssl-libs` | 1.1.1f-15.p37.ky10 | **升级** → Fedora 44 | 3.5.5（要求 `[3.5.5, 3.6.0)`） |

> **为什么是 Fedora 44**：它同时满足全部版本区间（Fedora 43 的 openssl 是 3.5.1，差一点点；45 是 4.0.3，太激进）。
> **python3 / krb5-libs 为什么「装完还要卸」**：它们不在任何安装列表里，但会被**传递依赖**拖进来 ——
> 麒麟的 `openssl-libs` 强制 requires `crypto-policies`，而 `crypto-policies` 的 requires 里有
> `/usr/bin/python3`（文件依赖）；`python3` 又 requires `libnsl2` + `libtirpc`，`libtirpc` requires
> `krb5-libs`。所以 runtime 模式在 dnf 装完之后（实际装 79 个包）用
> `rpm -e --nodeps --noscripts` 精确卸掉 `python*` / `krb5-libs` / `libtirpc` / `libnsl2` 这 6 个包，
> 最终 73 个包。`crypto-policies` 的配置文件保留（它引用的 `/usr/bin/python3` 已删 —— 只是元数据悬空，
> 运行期不调它，`/etc/crypto-policies/**` 仍被 OpenSSL 3 正常读取）。
>
> 覆盖用 `rpm --root=/out -U --oldpackage --nodeps --replacefiles --noscripts`（`--oldpackage` 是因为麒麟的
> `openssl-libs` 带 epoch 1，Fedora 的 epoch 是 0，不写这个开关 rpm 会当成「降级」拒装）。
>
> **附带影响**（已知、可接受）：
> * 运行镜像里**没有 `rpm` / `dnf` 命令** —— rpm 自身链 `libcrypto.so.1.1`，OpenSSL 升到 3 之后它本来就跑不动；
>   最终包清单写在 `/usr/share/kylin-packages.txt`，`/var/lib/rpm/Packages`（bdb）保留给扫描器读取。
> * `coreutils` 的 7 个二进制（`md5sum` / `sha*sum` / `sort`）链 `libcrypto.so.1.1`，升级后不可用；
>   其余 98 个（`cat` / `ls` / `head` / `grep` 等）不受影响，CI 与运行期都不依赖那 7 个。
> * `glibc-all-langpacks` 不装 → 没有额外 locale 数据，`C.UTF-8` 由 glibc 2.43 内建提供。