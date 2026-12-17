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

# 4、国产化镜像（openEuler 24.03-LTS / arm64）
> 适合：信创国产化交付场景
> 基座：openEuler 24.03-LTS（社区版、免费、RPM 系、glibc 2.38 / GCC 12.3.1）
> 架构：aarch64（鲲鹏 / 飞腾）
> 镜像由 GitHub Actions 在 CI 里构建并推送到 GHCR，同时产出离线 tar 包

## 拉取镜像
```bash
docker pull ghcr.io/dio-del/funasr-wss:openeuler-arm64-latest --platform linux/arm64
```

## 改成本地固定 tag（防止 latest 漂移）
```bash
docker tag ghcr.io/dio-del/funasr-wss:openeuler-arm64-latest funasr-openeuler-arm64-20260716-djh:latest
```

## docker 启动流程（国产化 arm64 镜像）
```bash
docker run -d \
    --platform linux/arm64 \
    -p 10095:10095 \
    --name funasr-wss-openeuler-arm64 \
    -v /mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/models:/home/funasr/models \
    funasr-openeuler-arm64-20260716-djh:latest \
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
docker logs -f funasr-wss-openeuler-arm64
docker stop funasr-wss-openeuler-arm64
docker rm funasr-wss-openeuler-arm64
```

## 离线交付（客户内网无外网时）
CI 会同时产出 `funasr-wss-openeuler-arm64.tar.gz` 作为 artifact，导入方式：
```bash
gunzip -c funasr-wss-openeuler-arm64.tar.gz | docker load
```

> **交付不依赖 GHCR**：镜像构建、离线 tar 导出、冒烟测试三步都不需要 registry，
> 只有「推送到 GHCR」这一步需要，且它是 best-effort（推送失败不影响上面的产出）。
> 国产化镜像的冒烟测试直接跑这份离线 tar 包 —— 测的就是最终交付给客户的那份产物。
>
> 若推送到 GHCR 持续失败（`denied: installation not allowed to Write organization package`），
> 需在组织 **Settings → Packages** 里把 package 关联到本仓库，或改用 PAT。
> CI 里国产化 build job 已声明 `permissions: packages: write`，一般无需额外配置。

若客户环境无法访问 Docker Hub，基础镜像可改用官方 rootfs 包（40.7 MB）：
```bash
wget https://mirrors.aliyun.com/openeuler/openEuler-24.03-LTS/docker_img/aarch64/openEuler-docker.aarch64.tar.xz
echo "c5742df6c1230bc326fd22f0f358654adc4fb4ca6dbce23d8ed044fd1d47b65e  openEuler-docker.aarch64.tar.xz" | sha256sum -c -
```

## 与 Ubuntu 版的差异说明
- **二进制必须在 openEuler 内编译**：Ubuntu 24.04 编出的二进制需要 `GLIBC_2.34` + `GLIBCXX_3.4.32`，在 openEuler（glibc 2.38 / libstdc++ 12.3.1）上会启动失败。CI 的 `build-image-openeuler` job 已在 openEuler 容器内完成编译，并有 ABI 上限断言守着。
- **OpenSSL 3.6.1 仍由源码编译**：openEuler 自带 OpenSSL 3.0.12（SONAME 同为 `libssl.so.3`），与镜像里的 3.6.1 可覆盖，策略与 Ubuntu 版一致。
- **运行镜像不含任何编译工具链/开发包**：实测运行时依赖闭包 69 个包，零 `gcc` / `make` / `*-devel`。CI 的 `test-image-openeuler` job 有断言守着，并会扫描所有 `.so` 的 `ldd` 结果，出现 `not found` 即失败。
- **不安装 ffmpeg / openblas**：二者都未被二进制链接（`ENABLE_FFMPEG` 默认 OFF），而 openEuler 的 `ffmpeg-libs` 会拖进 357 个包含图形栈的包、`openblas` 会拖进 `openblas-devel`。
- 龙芯（LoongArch64）暂不支持，原因见 [CLAUDE.md](CLAUDE.md)。

---

# 5、国产化镜像（银河麒麟 V10 SP3 / arm64）
> 适合：招标点名「银河麒麟」的信创交付场景
> 基座：银河麒麟高级服务器操作系统 V10 SP3（glibc 2.28 / gcc 7.3.0 / OpenSSL 1.1.1f）
> 架构：aarch64（鲲鹏 / 飞腾）
> 镜像由 GitHub Actions 在 CI 里构建并推送到 GHCR，同时产出离线 tar 包

## 拉取镜像
```bash
docker pull ghcr.io/dio-del/funasr-wss:kylin-arm64-latest --platform linux/arm64
```

## 改成本地固定 tag（防止 latest 漂移）
```bash
docker tag ghcr.io/dio-del/funasr-wss:kylin-arm64-latest funasr-kylin-arm64-20260716-djh:latest
```

## docker 启动流程（麒麟 arm64 镜像）
```bash
docker run -d \
    --platform linux/arm64 \
    -p 10095:10095 \
    --name funasr-wss-kylin-arm64 \
    -v /mnt/c/Users/xuptd/Desktop/CMB-WSL/funasr-cpp-online/models:/home/funasr/models \
    funasr-kylin-arm64-20260716-djh:latest \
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
仓库里提供了从官方源自建基础镜像的脚本：

```bash
# 1) 构建麒麟基础镜像（产物 funasr-kylin-base:10-sp3）
ARCH=aarch64 bash src/websocket/docker/build-kylin-base.sh

# 2) 构建应用镜像
docker build -f src/websocket/docker/Dockerfile.kylin \
  --build-arg BASE_IMAGE=funasr-kylin-base:10-sp3 \
  -t funasr-wss-kylin:arm64 <构建上下文>
```

若贵方已有授权的麒麟基础镜像，直接 `--build-arg BASE_IMAGE=<你们的镜像>` 即可，无需改 Dockerfile。

脚本内部做的事：引导容器（公开的 openEuler，仅用来跑 dnf）+ `dnf --installroot` 把麒麟的包装进容器内的 `/out` → 打成 tar 流 → 校验完整性 → `docker import` 成镜像。因为 `--installroot` 与引导容器文件系统隔离，**装进 rootfs 的是麒麟自己的 glibc 2.28**，引导容器是哪个发行版不影响结果。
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

## 与 openEuler 版的差异说明
- **基础镜像需自建**：麒麟容器镜像受限访问，官方 yum 源公开可用，脚本用引导容器 + `dnf --installroot` 产出真正的麒麟 V10 SP3 rootfs。
- **二进制必须在麒麟内编译**：Ubuntu 24.04 编出的二进制需要 `GLIBC_2.34` + `GLIBCXX_3.4.32`，麒麟（glibc 2.28 / libstdc++ 7.3.0）跑不了。CI 有 ABI 上限断言守着（`GLIBC_ <= 2.28`、`GLIBCXX_ <= 3.4.24`）。
- **OpenSSL 用发行版的 1.1.1f**（`libssl.so.1.1`），不编译自定义 3.6.1 —— 两者 SONAME 不同，openEuler 那套「覆盖同 SONAME」的策略在麒麟上不成立。TLS 由 websocketpp 提供，兼容性已核实。
- **运行镜像不含任何编译工具链/开发包**：实测运行时依赖闭包 42 个包，零 `gcc` / `make` / `*-devel`；CI 会扫描所有 `.so` 的 `ldd` 结果，出现 `not found` 即失败。
- 三条国产化流水线互不影响：Ubuntu（amd64/arm64）、openEuler（arm64）、银河麒麟（arm64）。