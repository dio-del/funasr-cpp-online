# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 项目是什么

**FunASR**（阿里巴巴达摩院语音工具包）的 C++ 实现，提供一个 **WebSocket 流式 ASR 服务端**，以及发布到 GHCR 的多架构 Docker 镜像（`ghcr.io/dio-del/funasr-wss`）。

仓库分为两层，必须结合起来理解：

| 层 | 路径 | 内容 |
|---|---|---|
| 推理运行时 | `src/onnxruntime/` | 模型推理 + 一套纯 C API（`include/funasrruntime.h`），编译产物为 `libfunasr.so` |
| 服务端应用 | `src/websocket/` | 基于该 API 的 WebSocket 服务端/客户端、Docker 打包与 CI |

模型（Paraformer、FSMN-VAD、CT-Transformer 标点、FST-ITN、ngram-LM 热词偏置）**不在仓库里**，运行时从 ModelScope 拉取或预先挂载。

## 目录结构

```
src/onnxruntime/        libfunasr.so —— 推理引擎
  include/funasrruntime.h   对外 C API（服务端只用这一层接口）
  src/                  paraformer(.cpp)、paraformer-online.cpp、fsmn-vad*.cpp、
                        ct-transformer*.cpp、itn-processor.cpp、bias-lm.cpp、
                        tpass-stream.cpp、tpass-online-stream.cpp、tokenizer、resample
  third_party/          glog、gflags、openfst、yaml-cpp、kaldi、kaldi-native-fbank、jieba
src/websocket/
  CMakeLists.txt        全仓库唯一的 CMakeLists，工程名 "FunASRWebscoket"
  bin/                  服务端 + 客户端可执行文件
    websocket-server-2pass.{h,cpp}   生产用服务端（2pass）
    websocket-server.{h,cpp}         仅离线的老版服务端（会编译，但不进镜像）
    funasr-wss-server-2pass.cpp      main()、TCLAP 参数解析、模型下载
  docker/               Dockerfile + entrypoint.sh + 按架构区分的 ONNX/FFmpeg 目录
  third_party/          已内置的 asio、websocketpp、nlohmann/json
src/test/               funasr_wss_client-10095.py（Python 客户端）+ wav 测试音频
models/                 已下载好的 ModelScope 模型（gitignored），见"模型"一节
build/                  CMake 构建目录（gitignored）
```

## 编译

CMakeLists 在 `src/websocket/`，**不在仓库根目录**。

```bash
# 在仓库根目录执行
cmake -S src/websocket -B build \
  -DCMAKE_BUILD_TYPE=Release \
  -DONNXRUNTIME_DIR=/abs/path/to/onnxruntime-linux-x64-1.14.0 \
  -DFFMPEG_DIR=/abs/path/to/ffmpeg-master-latest-linux64-gpl-shared \
  -DENABLE_PORTAUDIO=OFF
cmake --build build --parallel $(nproc)
```

产物：`build/bin/funasr-wss-server-2pass` 和 `build/src/libfunasr.so`。

几个非常容易踩的坑：

- **`ONNXRUNTIME_DIR` 和 `FFMPEG_DIR` 必须写绝对路径。** CMake 会把相对 `-D` 值相对 `CMAKE_CURRENT_SOURCE_DIR`（即 `src/websocket/`）解析，而不是相对当前工作目录，结果会静默拼成 `src/websocket/src/websocket/...` 这种双层路径。
- `src/websocket/test_glob.cmake` 里同样的坑 —— 那只是一个调试头文件查找逻辑的临时文件，不参与构建。
- `src/websocket/CMakeLists.txt` 在 `${ONNXRUNTIME_DIR}/include` 下找不到 `onnxruntime_run_options_config_keys.h` 时会直接 FATAL_ERROR（该头文件在不同 ONNX Runtime 版本中位置不同，CMake 里用递归 glob 兼容处理）。
- Ubuntu 上需要的系统包：`libopenblas-dev`、`libssl-dev`（OpenSSL 是 `find_package(OpenSSL REQUIRED)`）、`libasound2t64`（portaudio）。`ENABLE_PORTAUDIO=OFF` 可以去掉 portaudio 和麦克风客户端。
- asio 是 standalone 版（不是 boost）：服务端头文件里 `ASIO_STANDALONE 1`。
- `src/websocket/third_party/{asio,websocket,nlohmann}` 已经内置，`FetchContent` 会直接跳过，**配置阶段不需要联网**。
- 上游 `README.md` 提到 `src/websocket/docker/build.sh`，但**这个文件并不存在**。Docker 构建由 CI 驱动（见下文），没有本地脚本。

## 运行服务端

```bash
./build/bin/funasr-wss-server-2pass \
  --download-model-dir /abs/path/to/models \
  --model-dir        damo/speech_paraformer-large-vad-punc_asr_nat-zh-cn-16k-common-vocab8404-onnx \
  --online-model-dir damo/speech_paraformer-large_asr_nat-zh-cn-16k-common-vocab8404-online-onnx \
  --vad-dir          damo/speech_fsmn_vad_zh-cn-16k-common-onnx \
  --punc-dir         damo/punc_ct-transformer_zh-cn-common-vad_realtime-vocab272727-onnx \
  --itn-dir          thuduj12/fst_itn_zh \
  --lm-dir           damo/speech_ngram_lm_zh-cn-ai-wesp-fst \
  --port 10095
```

`src/run_server_2pass.sh` 是一个可用的封装脚本，参数相同（注意它假设你先 `cd src/`）。

**SSL 是隐式开启的**：只有当 `--certfile` 指向的文件在磁盘上真实存在时（`access(..., F_OK)`），服务端才会走 WSS。要跑明文 WS，传空路径或一个不存在的路径即可 —— 默认值 `../../../ssl_key/server.crt` 本来就不存在，所以默认实际就是明文 WS。

### 模型

`--download-model-dir` 既是下载目录也是查找路径。对每个组件，服务端会执行
`python -m funasr.download.runtime_sdk_download_tool --type onnx --quantize True --model-name <name> --export-dir <dir> --model_revision <rev>`。
如果 `--model-name` 对应的路径在磁盘上已存在，就**就地使用**；否则下载到 `<dir>/<namespace>/<model-name>/`。

Docker 镜像里**没有 Python**，所以在容器里下载必然失败（只会打一条 INFO 日志）。模型必须在宿主机预先下载好并 bind-mount 进去。仓库里的 `models/` 目录已经是 ModelScope 的目录结构（`models/damo/...`、`models/thuduj12/...`），README 中挂载到 `/home/funasr/models` 的就是它。

每个模型目录需要包含 `model_quant.onnx`（`--quantize false` 时用 `model.onnx`），以及相应的 `config.yaml`/`am.mvn`。ITN 目录需要 `zh_itn_tagger.fst` + `zh_itn_verbalizer.fst`；LM 目录需要 `TLG.fst`。

## 测试

仓库里没有单元测试框架。测试手段就是用 Python WebSocket 客户端驱动一个真实运行的服务端。

```bash
pip install websockets
python3 src/test/funasr_wss_client-10095.py \
  --audio_in src/test/asr_example.wav \
  --host localhost --port 10095 --mode 2pass
```

- 在 Linux 下**必须显式传 `--audio_in`**（默认值是 Windows 路径 `.\asr_example.wav`）；不传则采集麦克风输入（需装 PyAudio）。
- `--mode` 取值 `offline | online | 2pass`；`2pass` 会同时走在线和离线解码。
- `--seq_header` 取值 `1`（默认，开）/ `0`（关）：是否给二进制帧前置 4 字节大端序号头。服务端回包的 `online_seq` 字段与之对应。
- `--send_without_sleep` 不按实时节奏 sleep，用于压测。
- 客户端会在 `--log_dir`（默认 `./asr_logs`）下按会议写入 `events.jsonl` + `meta.json`。
- 测试音频：`src/test/asr_example.wav`（短）、`src/test/qifengle.wav`（约 10 MB）。

## Docker

`src/websocket/docker/Dockerfile` 基于 `ubuntu:26.04`，**多阶段构建**，并且**只负责拷贝本地已编译好的二进制 —— 它不编译本项目**。构建上下文必须包含：

```
Dockerfile
funasr-wss-server-2pass          # 来自 build/bin/
funasr-build/                     # 来自 build/ 的 *.so（libfunasr.so、glog、gflags、fst 等）
onnxruntime-<arch>/               # amd64 | arm64
ffmpeg-<arch>/
openssl-3.6.1.tar.gz
```

三个阶段：

| 阶段 | 内容 |
|---|---|
| `base` | 只配置 apt 镜像源（arm64 走 ports.ubuntu.com，amd64 走 aliyun），两个子阶段继承 |
| `builder` | 装 `build-essential` + `perl`，源码编译 OpenSSL 3.6.1 到 `/opt/app/openssl-3.6.1` |
| `runtime` | **最终发布的镜像**。只装运行时依赖（`libstdc++6`、`libgcc-s1`、`libopenblas0`、`libasound2t64`、`ca-certificates`），从 builder 拷 OpenSSL 安装树，再拷本项目的二进制和 `.so` |

**为什么必须分阶段**：早先是单阶段构建，`build-essential` 装完就留在最终镜像里，镜像扫描平台会把 `gcc` / `cpp` 报成风险组件（CVE-2020-11023，版本区间匹配过宽的误报，但处置方式一样）。运行镜像本来就不需要编译器，拆开后两个组件直接消失。CI 的 `test-image` job 里有一条断言守着这个约束（镜像内不得出现 `gcc` / `cpp` / `g++` / `make` / `binutils` 等编译工具链包）。

注意 `gcc-N-base` 仍然存在：它是 `libstdc++6` / `libgcc-s1` 的硬依赖，只提供 `libgcc_s.so.1` 这类运行时文件，不含编译器，无法也不应移除。

`src/websocket/docker/onnxruntime-amd64` 和 `ffmpeg-amd64` 是指向仓库根目录解压根的软链接；CI 用 `cp -rL` 重新拷贝成真实目录，因为 `docker build` 无法解析指向上下文之外的软链接。

架构映射：`ARG TARGETARCH` → OpenSSL Configure 的 `linux-x86_64` / `linux-aarch64`，系统库目录则用 `x86_64-linux-gnu` / `aarch64-linux-gnu`。OpenSSL 的默认 `libdir` 在两个平台上不一致，所以 Dockerfile 既传了 `--libdir=lib`，又在 builder 阶段用 `test -f .../lib/libssl.so.3` 断言它确实落在 `lib/` 下 —— 不然 runtime 阶段会静默回退到发行版的 `libssl3t64`。

`src/websocket/docker/entrypoint.sh` 把环境变量（`MODEL_DIR`、`VAD_DIR`、`PORT`、`DECODER_THREAD_NUM` 等）映射成命令行参数，并自动计算线程池大小（`io_thread_num = ceil(cpus/16)`，`model_thread_num = 1`）。注意 entrypoint **不是**镜像的 `ENTRYPOINT` —— Dockerfile 只设了 `WORKDIR /workspace` 并拷贝二进制；README 里的 `docker run` 是显式覆盖了启动命令。

## CI（`.github/workflows/build-image.yml`）

四个 job，各自跑在**原生架构** runner 上（`ubuntu-24.04` 和 `ubuntu-24.04-arm`），不使用 QEMU 模拟：

1. `build-binary` —— 按架构 cmake 配置 + 编译，上传 `funasr-wss-server-2pass` 和 `*.so` 产物。
2. `build-image` —— 组装 Docker 构建上下文，`docker/build-push-action`（`target: runtime`）推送 `ghcr.io/<owner>/funasr-wss:{amd64|arm64}-latest` 和 `:{sha}-{arch}`（PR 不推送）。
3. `test-image` —— 冒烟测试：拉镜像，用 `--help` 跑一遍二进制，grep 检查 `funasr-wss-server-2pass` 和 `model-dir`；再断言**最终镜像里没有编译工具链**（`gcc` / `cpp` / `g++` / `make` / `binutils` 等，`gcc-N-base` 除外）且 `openssl version` 是 3.6.1。
4. `test-image-e2e` —— 启动容器，等待 10095 端口，用 Python 客户端跑两个 wav，把转写结果作为 artifact 上传。**它不校验识别准确率** —— CER/WER 校验是后续待办。

## 国产化镜像（openEuler / arm64）

`src/websocket/docker/Dockerfile.openeuler` 是国产化版本，基于 `openeuler/openeuler:24.03-lts`（社区版、免费、RPM 系、glibc 2.38 / GCC 12.3.1），目标架构 **aarch64**（鲲鹏 / 飞腾）。

**与 Ubuntu 版的根本差异 —— 编译基座必须等于运行基座。**

Ubuntu 24.04（glibc 2.39 / GCC 13.3）编出的二进制需要 `GLIBC_2.34` + `GLIBCXX_3.4.32`；openEuler 24.03 是 glibc 2.38 / libstdc++ 12.3.1（最高 `GLIBCXX_3.4.30`）。直接 COPY 进去会在启动时报 `GLIBC_2.34 not found`。`-static-libstdc++` 只能解决 GLIBCXX，解决不了 GLIBC。

所以 `build-image-openeuler` job **在 openEuler 容器内完成编译**（源码 bind mount 进容器，产物留在挂载目录），而不是在 runner 上编好再换皮。CI 里有一条 ABI 上限断言守着这个约束：

```
check_le "$MAXG" "2.38"  "GLIBC_"
check_le "$MAXX" "3.4.30" "GLIBCXX_"
```

预编译的第三方库不受影响（实测 `onnxruntime-linux-aarch64-1.17.1` → `GLIBC_2.16` / `GLIBCXX_3.4.19`）。

### 与 Ubuntu 版的逐项差异

| 项 | Ubuntu 版 | openEuler 版 |
|---|---|---|
| 包管理 | apt | dnf（rpm） |
| 源 | ports.ubuntu.com / mirrors.aliyun.com/ubuntu | mirrors.aliyun.com/openeuler 的 `OS` + `everything` + `update` 三个仓库 |
| 编译工具链 | `build-essential` | `gcc` `gcc-c++` `make` |
| 运行时包 | `libstdc++6` `libgcc-s1` `libopenblas0` `libasound2t64` | `libstdc++` `libgcc` `alsa-lib` `ca-certificates` |
| 系统库目录 | `/usr/lib/x86_64-linux-gnu` | `/usr/lib64` |
| 工具链断言 | `dpkg -l` | `rpm -qa` |
| ffmpeg | 从仓库拷贝预编译 .so 到 `/opt/ffmpeg` | 不安装（`ENABLE_FFMPEG` 默认 OFF，未被链接） |

openEuler 版的运行时依赖闭包实测 **69 个包**，零 `gcc` / `make` / `*-devel`。

### CI 里推送 GHCR 的权限要求（踩过坑）

国产化的 build job 必须显式声明：

```yaml
permissions:
  contents: read
  packages: write
```

**否则** `GITHUB_TOKEN` 无权推送 GHCR，报错是：

```
denied: installation not allowed to Write organization package
```

这不是构建问题，而是令牌权限问题。Ubuntu 的 `build-image` job 一直有这段声明，新增国产 job 时漏掉就会踩。

### 交付不依赖 registry

国产化的 build / test job 已经做到**完全不依赖 GHCR**：

| 环节 | 做法 |
|---|---|
| 构建 | 原生 `docker build`（不用 buildx —— 国产化只做 arm64，且 buildx 的 `docker-container` driver 对 `--load` 的支持各版本不一致） |
| 离线交付 | `docker save \| gzip` → 产物作为 **CI artifact** 上传，**无条件执行** |
| 冒烟测试 | test job 下载 artifact → `docker load` → 基于本地镜像测试 |
| 推送 GHCR | 独立步骤 + `continue-on-error: true`，**失败不阻断 job** |

这样设计的理由：

1. 信创交付的**核心产物就是离线 tar 包**，它不该被 registry 的可用性绑架。
2. 推送失败不该连累构建与验证 —— 之前 `docker/build-push-action` 把 build 和 push 绑在一起，
   一推失败整个 job 就红，后面的离线 tar 导出根本不会执行。
3. 测的就是**最终交付给客户的那份产物**，而不是从 registry 重新拉的另一个副本。

顺带的收益：PR 场景现在也会完整构建并验证国产化镜像（以前 `push: false` 等于跳过构建）。

若推送持续失败，通常是仓库/组织的 package 权限没配好，可在组织
**Settings → Packages → Package settings** 里把该 package 关联到本仓库，
或改用 PAT（`packages: write` 权限）作为 `secrets` 传入。

### 三个容易踩的坑

**1. `openssl-devel` 必须显式安装。** `src/websocket/CMakeLists.txt` 里有 `find_package(OpenSSL REQUIRED)`。Ubuntu 那条流水线没装 `libssl-dev` 也能过，是因为 GitHub 的 `ubuntu-24.04` runner 预装了它 —— openEuler 基础镜像没有这个前提，缺了会直接 configure 失败。openEuler 的 openssl 是 3.0.12，SONAME 仍是 `libssl.so.3`，与镜像里 builder 编出的 3.6.1 同 SONAME，可直接覆盖（和 Ubuntu 版「链 3.0.x、跑 3.6.1」的策略一致）。

**2. 不要用 `cmp`。** `cmp` 由 `diffutils` 包提供，而 `diffutils` 在 Debian/Ubuntu 是 `Priority: required` 的基础包，在 openEuler 的 RPM 基础镜像里却**不存在** —— 首次构建就因此报 `cmp: command not found`。改用 `sha256sum`（属于 `coreutils`，而 `coreutils` 是 `dnf` 自身的硬依赖，必然存在），顺带把逐字节比较升级成哈希比较。

> 排查这类问题的通用手法：把 openEuler 仓库的 `repodata/primary.sqlite.bz2` 下载下来，用 sqlite3 读 `packages` / `requires` / `provides` / `files` 四张表，自行计算依赖闭包并反查每个命令由哪个包提供。
>
> **两个坑**：(a) `pkgKey` 是各仓库独立的 rowid，合并多仓库时必须用 `(repo, key)` 复合键，否则依赖图错乱；(b) `provides` 里的库名形如 `libX11.so.6()(64bit)`，去掉 `(64bit)` 后要**同时**以简化名建索引，否则所有 `.so` 依赖都会漏算。

**3. 不要装 `ffmpeg`，也不要装 `openblas`。**

- `ffmpeg` 根本没被链接 —— `src/onnxruntime/CMakeLists.txt` 里是 `option(ENABLE_FFMPEG "..." OFF)`，默认关闭且无任何流程传 `-DENABLE_FFMPEG=ON`。Ubuntu 镜像同样不带 ffmpeg 运行时库。更严重的是 openEuler 的 `ffmpeg-libs` 硬依赖 `libX11`/`libcairo`/`libvpx`/`libx264`/`gtk3`/`qt5`/`python3`/`mesa`/`ghostscript`…，实测闭包会膨胀到 **357 个包**，且混进 `shadow-subid-devel`，直接触发 CI 的「运行镜像不得含 `-devel`」断言。
- `openblas` 在 openEuler 会**反向依赖 `openblas-devel`**（SONAME 符号链接放在 devel 里），并拖进 `pkgconf` / `libgfortran` / `libgomp` / `*-srpm-macros`。而项目根本不需要 BLAS —— `onnxruntime` 的 DT_NEEDED 里没有 `libopenblas`（BLAS/GOMP/gfortran 符号数为 0），本项目 `EXTRA_LIBS = pthread yaml-cpp csrc kaldi-decoder fst glog gflags` 同样不含 BLAS。

### CI 里的额外关卡

`test-image-openeuler` 除了「无编译器/无 `-devel` 包」和「OpenSSL 为 3.6.1」两条断言，还会用 `ldd` 扫描镜像里所有 `.so`，**发现任何 `not found` 直接让 job 失败**。这条能拦住「二进制开了 `ENABLE_FFMPEG` 却没装 ffmpeg」这类缺库问题。

### 离线交付

CI 的 `build-image-openeuler` 会额外产出 `funasr-wss-openeuler-arm64.tar.gz`（`docker save | gzip`）并作为 artifact 上传，用于客户内网离线导入。

若客户环境无法访问 Docker Hub，基础镜像可改用官方 rootfs 包：

```
https://mirrors.aliyun.com/openeuler/openEuler-24.03-LTS/docker_img/aarch64/openEuler-docker.aarch64.tar.xz
# sha256: c5742df6c1230bc326fd22f0f358654adc4fb4ca6dbce23d8ed044fd1d47b65e
```

### 龙芯 LoongArch64 尚未支持

如果目标 CPU 包含龙芯，本方案不适用，阻塞点有四个：Microsoft 不提供 LoongArch64 的 ONNX Runtime 预编译二进制；仓库里的 ffmpeg 只有 linux64/linuxarm64；Dockerfile 的 OpenSSL Configure 目标只映射了 x86_64/aarch64；CI 没有 LoongArch runner（只能 QEMU 模拟，编 ORT 极慢）。

## 国产化镜像（银河麒麟 V10 SP3 / arm64）

`src/websocket/docker/Dockerfile.kylin` 是**银河麒麟**版本，基于「银河麒麟高级服务器操作系统 V10 SP3」，目标架构 **aarch64**（鲲鹏 / 飞腾）。与 openEuler 版并列，都属国产化交付方案。

### 与 openEuler 版的差异

| 项 | openEuler 版 | 银河麒麟版 |
|---|---|---|
| 基础镜像 | `openeuler/openeuler:24.03-lts`（公开） | **需自建**（见下），或用贵方授权的 SWR 镜像 |
| 发行版版本 | 24.03-LTS | V10 SP3 |
| glibc | 2.38 | **2.28** |
| gcc / libstdc++ | 12.3.1 → `GLIBCXX_3.4.30` | **7.3.0 → `GLIBCXX_3.4.24`** |
| OpenSSL | 自编 3.6.1（`libssl.so.3`） | **发行版 1.1.1f（`libssl.so.1.1`）** |
| Dockerfile 阶段 | base / builder / runtime | **base / runtime**（无需 builder） |
| 运行时闭包 | 69 包 | **42 包** |

### 基础镜像为什么得自建

麒麟的容器镜像在 Docker Hub 上返回 **403**（受限访问，需华为云账号认证）。实测校准：

```
library/alpine       -> 200
openeuler/openeuler  -> 200
ddn-kylin/kylin      -> 403   ← 存在但需授权
ddn-kylin/ubase      -> 403
```

但麒麟的**官方 yum 源是完全公开的**：

```
https://update.cs2c.com.cn/NS/V10/V10SP3/os/adv/lic/{base,updates}/<arch>/
```

（`base` / `updates` 分别是基础与增量更新通道；架构有 `aarch64` / `x86_64` / `loongarch64`。）

所以 `src/websocket/docker/build-kylin-base.sh` 用「引导容器 + `dnf --installroot`」把麒麟的包装进一个空目录，`docker import` 成基础镜像。引导容器只是用来跑 dnf（默认用公开的 `openeuler/openeuler:24.03-lts`）—— 因为 `--installroot` 与引导容器自身文件系统隔离，装进 rootfs 的仍然是麒麟自己的 glibc 2.28。

```bash
ARCH=aarch64 ./src/websocket/docker/build-kylin-base.sh
# -> funasr-kylin-base:10-sp3
```

若贵方已有可用的麒麟基础镜像，`Dockerfile.kylin` 支持 `--build-arg BASE_IMAGE=<你们的镜像>` 覆盖，无需改文件。

#### build-kylin-base.sh 里踩过的坑

**1. rootfs 不要落在 host 上。** 最初把 `$WORKDIR` bind mount 进容器，`dnf --installroot` 以 root 身份写入后，host 上的普通用户**无权删除**（CI 报了一屏 `rm: cannot remove '/tmp/tmp.XXXX/usr/sbin/...': Permission denied`）。现在改成 rootfs 全程留在容器内，容器结束时 `tar` 成流写到 host 的临时文件（该文件属 host 用户，可正常删除），再 `docker import`。

**2. tar 流必须独占 stdout。** 不能用 `exec 1>&2` 把 stdout 整体指向 stderr —— 那样 tar 也跟着进了 stderr，管道给 `docker import` 的就是垃圾（实测 `tar: This does not look like a tar archive`）。正确做法是 **stdout（fd 1）只留给 tar**，所有 dnf 日志与 `echo` 逐条用 `>&2` 重定向。

**3. 必须装 `kylin-release`。** `/etc/os-release`、`/etc/kylin-release`、`/etc/system-release` 都由它提供，缺了就没有发行版标识，脚本里的「校验 rootfs 确实是麒麟」会直接失败。

**4. `dnf --installroot` 读的是 installroot 的 repo 配置，不是宿主的。**
这一条直接导致 CI 报 `Error: Unknown repo: 'kylin-base'`（第一笔 dnf 事务成功、第二笔失败）。
原因链：

- `dnf` 带 `--installroot=DIR` 时，**优先从 `DIR/etc/yum.repos.d/` 读 repo 定义**，只有该目录不存在时才回退到宿主路径。
- `kylin-repos` 包会往 installroot 里装一个**官方** repo 文件 `kylin_aarch64.repo`（repo id 是 `ks10-adv-os` / `ks10-adv-updates` / `ks10-adv-addons`，**不是** `kylin-base`）。
- 于是第一笔事务时 `/out/etc/yum.repos.d` 还不存在 → dnf 回退读宿主目录 → 找得到我们写的 `kylin.repo` → 成功；
  第一笔事务装上 `kylin-repos` 之后该目录出现了 → 第二笔事务改读 installroot 目录 → 只看得到官方文件 → `Unknown repo: 'kylin-base'`。

**修法**：repo 文件**写进 installroot**（`/out/etc/yum.repos.d/kylin.repo`），并且在容器里 `rm -f /etc/yum.repos.d/*.repo` 清空宿主目录。这样无论 dnf 读哪个目录，`kylin-base` 都只存在一份定义，不会出现 id 冲突。

**5. dnf 选项必须用数组拼，不能用字符串变量。** 写成 `dnf_opts="--disablerepo=* ..."` 再 `$dnf_opts` 展开时，未加引号的 `*` 会被 **pathname expansion** 替换成当前目录的文件名，选项直接失效。用 bash 数组 `dnf_opts=("--disablerepo=*" ...)` + `"${dnf_opts[@]}"` 才安全。

另外脚本会先 `tar -tf` 校验 tar 流完整性，再 `docker import` —— 容器内安装失败时 tar 是不完整的，必须在这里就挡住，否则会导出一个半截镜像而真正的错误被掩盖。

**6. 引导镜像的 rpmdb 后端必须与麒麟一致（`bdb`）。**
这是最隐蔽的一个坑：rootfs 的**内容**完全正确、`/etc/os-release` 也确实是麒麟，
但**麒麟自己的 rpm 读不出任何包** —— `rpm -q glibc` 报 `package glibc is not
installed`（exit 5），后续在镜像里 `dnf install` 也会把已装的包当成没装。

原因：麒麟 V10 SP3 的 rpm 4.15.1 在 `/usr/lib/rpm/macros` 里写死（实测 RPM 内容）

```
%_dbpath     %{_var}/lib/rpm   ->  /var/lib/rpm
%_db_backend bdb               ->  Berkeley DB
```

而**引导容器的 rpm 决定了 rootfs 里 rpmdb 的格式与路径**。实测各 openEuler 版本：

| 引导镜像 | rpm | `%_db_backend` | 可用 |
|---|---|---|---|
| openEuler 20.03-LTS | 4.15.1 | **bdb** | ✅ |
| openEuler 22.03-LTS | 4.17.0 | ndb | ❌ |
| openEuler 24.03-LTS | 4.19.x | sqlite（已移除 bdb） | ❌ |

最初用的 24.03 就是 sqlite 后端，rpmdb 落在 `/usr/lib/sysimage/rpm/rpmdb.sqlite`，
麒麟的 rpm 只认 `/var/lib/rpm` 下的 BDB `Packages` 文件 → 全表读不到。

**修法**（三层防护）：
1. 引导镜像默认改用 `openeuler/openeuler:20.03-lts` 系列（rpm 4.15.1 + bdb，与麒麟同源同格式），
   候选列表按顺序 `docker pull`，第一个能拉下来的即用。
2. **容器内前置校验**：`rpm --eval %{_db_backend}` / `%{_dbpath}` 必须是 `bdb` / `/var/lib/rpm`，
   否则立刻失败并提示换引导镜像 —— 不再产出一个坏镜像再在事后迷路。
3. **导入前断言**：直接读 rootfs 里**麒麟自己**的 `macros`，按它期望的后端核对 db 文件
   （bdb→`<dbpath>/Packages`、ndb→`Packages.db`、sqlite→`rpmdb.sqlite`），并禁止出现
   与之冲突的文件。

> 注意 sed 正则要写成 `[[:space:]]\+`（至少一个空白）—— 否则 `%_dbpath_rebuild`
> 那一行也会被 `^%_dbpath` 误匹配。

**8. 引导镜像 openEuler 20.03 里没有 `tar`（24.03 有，20.03 没有）。**
换成 20.03（为了 bdb）后，打包 rootfs 直接报 `tar: command not found`（exit 127）。
20.03 是唯一 rpmdb 后端兼容的引导镜像，不能换回去 —— 所以改成**不依赖引导镜像自带 tar**：

```
if command -v tar >/dev/null 2>&1; then
  cd /out && tar --numeric-owner --owner=0 --group=0 -cf - .      # 引导容器自带
else
  chroot /out /usr/bin/tar --numeric-owner --owner=0 --group=0 -cf - -C / .
fi
```

麒麟 `tar` 1.32 装在 `/usr/bin/tar`，依赖只有 `libacl.so.1` + `libc.so.6(GLIBC_2.28)`
（实测 RPM requires），都随 `dnf install tar` 自动带入 rootfs —— 不需要网络，
也不依赖引导镜像里有什么。`-C / .` 是因为 chroot 后 `/` 就是 `/out`。

**10. dnf 命令名是 `makecache`，不是 `makcache`（拼写错误会直接 exit 1）。**
实测麒麟 `python3-dnf-4.2.23` 里有 `dnf/cli/commands/makecache.py`：

```python
class MakeCacheCommand(commands.Command):
    aliases = ('makecache', 'mc')
```

写成 `dnf makcache` 会被当成未知命令：
```
No such command: makcache. Please use /usr/bin/dnf --help
It could be a DNF plugin command, try: "dnf install 'dnf-command(makcache)'"
→ Error: Process completed with exit code 1.
```
（提示里的 `dnf-command(makcache)` 只是把拼错的名字原样回显，不是说真有这么个包。）

**处理**：干脆**去掉这个预检**，不依赖它 —— 因为
1. `makecache` 只拉元数据、**不校验包签名**，本来就发现不了签名问题；
2. 多一层预检 = 多一个失败模式，而且一旦"假失败"还会把 `gpgcheck=1` 白白降级成 `gpgcheck=0`；
3. 真正的兜底是 **install 级回退**（`dnf install ... || { 换自建源; 重试 }`），它同时覆盖
   签名失败和元数据拉不下来两种情况。

现在 base 阶段只做「选源 + `dnf clean all`」，不做 makecache。

> **`Dockerfile.kylin` 的 runtime 阶段也必须有 install 级回退**：`alsa-lib` 是
> build-kylin-base.sh **没装**的包，runtime 的 `dnf install` 会真正下载并做
> gpgcheck=1 签名校验 —— 官方源一出问题就会硬失败。另外 base 阶段的 `ARG` 不跨
> stage 继承，回退里要用的 `KY_REPO_ROOT` 必须在 runtime 阶段重新声明。

**9. 容器脚本里绝不能出现未转义的单引号（`bash -n` 查不出来）。**
容器脚本被外层 `bash -euxo pipefail -c '...'` 的单引号包裹，脚本内部出现未转义的
`'` 会让外层引号**提前闭合**，之后的文本被外层 shell 当命令解析。实测表现极具迷惑性：

```
qbad.sh: line 6: /var: Is a directory
bash: line 2: $1: unbound variable
qbad.sh: line 6: %{_var}: command not found
→ 退出码 127
```

`sed 's|%{_var}|/var|g'` 里的 `|` 被当成管道，`s` / `%{_var}` / `/var` / `g` 各自成了命令；
同时 docker run 收到的脚本参数被拼接破坏，容器脚本连 `$1` 都拿不到。

**正确写法**：容器脚本内一律用**双引号**（`sed -n "s/...//p"`、`printf "%s"`），
需要字面单引号时写 `'\''`。注意双引号对 `sed` 表达式是安全的 ——
`\+`、`%{_var}`、`|` 在双引号里都没有特殊含义。

> 这个坑真的踩过：一次改动把 `sed -n "s/...//p"` 写成了单引号版本，
> `bash -n` 照样通过、mock 端到端也照样通过（因为 mock 从 `$1` 取到的脚本
> 已经是外层解析后的结果，单引号早被剥离）—— 只有真实 CI 才会炸。
> 所以现在有 `src/websocket/docker/check-container-script.py` 做这两类静态审计
> （单引号转义 + stdout 纯净度），改完容器脚本**必须**跑一遍。

**7. `gpgcheck=1` 的回退必须覆盖到 `install`，不能只覆盖 `makcache`。**
`dnf makcache` 只拉元数据、**不校验包签名**，所以它成功不代表签名能过。
CI 编译步骤装的是 `gcc` / `openssl-devel` 等**基础镜像里没有**的包，会真正下载并校验签名 ——
一旦某个包的签名与镜像内置公钥对不上就会硬失败。现在编译步骤是
`dnf install ... || { write_kylin_repo; dnf clean all; dnf install ...; }`，
install 失败也回退到 `gpgcheck=0` 重试。

> 反过来，`Dockerfile.kylin` 的 runtime 阶段装的包（`ca-certificates` / `libstdc++` /
> `libgcc` / `openssl-libs` / `alsa-lib`）基础镜像里**已经有了**，`dnf install` 是
> no-op、根本不会触发签名校验，所以那里不需要回退。

#### 成品镜像的源配置与签名校验（合规点）

麒麟官方的 repo 文件（由 `kylin-repos` 包提供）本身就是完整的：

```
[ks10-adv-os]      enabled=1  gpgcheck=1  gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-kylin
[ks10-adv-updates] enabled=1  gpgcheck=1  gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-kylin
[ks10-adv-addons]  enabled=0  gpgcheck=1  gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-kylin
```

它引用的公钥由 **`kylin-gpg-keys`** 包提供（`/etc/pki/rpm-gpg/RPM-GPG-KEY-kylin`）。
只要把这个包装进镜像，**运行期就能开启 GPG 签名校验**，满足信创的供应链完整性要求。

因此分工是：

- **构建期**用自建的 `kylin.repo`（`gpgcheck=0`）—— 因为第一笔事务时公钥还没装进 installroot，签名校验无法自举。
- **成品镜像**里只保留官方 `kylin_aarch64.repo` + 官方公钥（脚本末尾会删掉自建的 `kylin.repo`，并断言官方 repo 文件与公钥存在）。
- `Dockerfile.kylin` 与 CI 的编译步骤都**优先用官方源**（gpgcheck=1），官方文件缺失或元数据拉取失败时才回退到自建源。

### 麒麟版不用自编 OpenSSL 的原因

openEuler 版的做法是「二进制链系统 OpenSSL 3.0.x（`libssl.so.3`）→ 运行期用自编 3.6.1 覆盖同 SONAME 的库」。这招在麒麟上**不成立** —— 麒麟自带 OpenSSL 1.1.1f，SONAME 是 `libssl.so.1.1`，与 `libssl.so.3` 是两套不同的 ABI，覆盖后没有任何东西会用到它。

所以麒麟版直接用发行版的 `openssl-libs 1.1.1f`（麒麟持续维护、已打 p37 补丁），二进制在麒麟内编译时链的就是 `libssl.so.1.1`，运行期自然对上。好处是**不需要 builder 阶段**，Dockerfile 简化为两阶段。

TLS 由 websocketpp 0.8.2 提供，只用到 `SSL_set_tlsext_host_name`（OpenSSL 1.0.2+ 就有），且 Ubuntu 那条流水线本来就用 OpenSSL 3.0.x 编过 —— 1.1.1f 只会更宽松，兼容性无风险。

### 麒麟版的 ABI 约束

麒麟是 gcc 7.3.0 / glibc 2.28，比 openEuler 低一档，断言上限随之收紧：

```
check_le "$MAXG" "2.28"  "GLIBC_"
check_le "$MAXX" "3.4.24" "GLIBCXX_"
```

预编译的 ONNX Runtime 1.17.1 只需 `GLIBC_2.16` / `GLIBCXX_3.4.19`，在麒麟的基线之上 ✅。

项目本身只用 C++14（`CMAKE_CXX_STANDARD 14`），全仓库无 `std::filesystem` / `std::optional` / `std::string_view` / `if constexpr` 等 GCC 8+ 特性 —— gcc 7.3.0 可正常编译。

> 已知短板：镜像里没有 Python、CI 也没挂载模型，所以 `test-image-e2e` 目前是空跑（服务端启动即退出，脚本用 `|| true` 吞掉了失败），检测不到运行时回归。真正的兜底是 `test-image` 里的 `--help` 冒烟测试（exec 时会解析整个 `DT_NEEDED` 闭包）和上面的工具链断言。

## 架构详解

### 引擎层（`src/onnxruntime`）

`funasrruntime.h` 是一层扁平的 C API，用不透明的 `FUNASR_HANDLE` / `FUNASR_RESULT` / `FUNASR_DEC_HANDLE` 指针。服务端只通过这一层与引擎交互。

关键入口：

- `FunTpassInit(model_path, thread_num)` → `TpassStream`：持有**离线** ASR 模型、在线标点模型、ITN 模型、离线 VAD。
- `FunTpassOnlineInit(tpass_handle, chunk_size)` → `TpassOnlineStream`：持有**在线** VAD 和流式 Paraformer（`ParaformerOnline`），以及切分音频用的 `chunk_len`。
- `FunTpassInferBuffer(...)` —— 2pass 的核心。每次调用：把 PCM 装进 `Audio` 对象 → `audio->Split(vad_online, chunk_len, ...)` → 逐 chunk 跑在线 ASR → 再对 VAD 切出的整句跑离线 → 加标点 → 可选 ITN。
- `FunASRWfstDecoderInit` / `FunWfstDecoderLoadHwsRes` / `FunWfstDecoderUnloadHwsRes` —— WFST 热词偏置解码器，**每个连接一个实例**。
- `CompileHotwordEmbedding` —— NN 热词路径，同样是每连接一份。

`ASR_TYPE` 决定流水线：`ASR_OFFLINE=0`、`ASR_ONLINE=1`、`ASR_TWO_PASS=2`。客户端 JSON 里的 `mode` 就映射到这三个值。

### 服务端层（`src/websocket/bin/websocket-server-2pass.cpp`）

两个 `asio::io_context`、两个线程池：

- `io_server` —— `io-thread-num` 个线程，跑 websocketpp 事件循环。
- `io_decoder` —— `decoder-thread_num` 个线程，跑实际推理。

每个连接对应一个 `FUNASR_MESSAGE`，保存累积的 PCM、`punc_cache`、连接级互斥锁，以及一个 `asio::io_context::strand`。**strand 是保证单连接解码顺序的关键** —— 解码任务通过 `post()` 投递到 strand 而不是就地执行，避免客户端发送过快导致同一连接的结果乱序。

两条不明显的生命周期规则：

- `msg["access_num"]` 是进行中解码任务的引用计数。`do_decoder` 在每一条退出路径上都要减一（包括提前 return 和异常处理分支）。
- `remove_hdl` **只有在** `access_num == 0 && is_eof == true` 时才释放该连接的解码资源。`check_and_clean_connection()` 在一个 detach 出来的线程上运行，每 5 秒轮询一次，通过 websocketpp 的连接状态（`!= 1` 表示非 open）判断连接是否已死。去掉 `access_num` 这层保护，很容易在 decoder handle 上踩到 use-after-free。

音频按 **800 采样 × 2 字节 = 16kHz 下 100ms** 切块。`do_decoder` 在 `size >= 800*2` 时持续排空缓冲区；剩余部分在最后一个 chunk 一次性 flush。

### WebSocket 协议

**客户端 → 服务端**

- *文本帧* = JSON 控制消息。可识别的字段：`wav_name`、`mode`、`wav_format`、`itn`、`audio_fs`、`chunk_size`、`hotwords`、`svs_lang`、`svs_itn`、`seq_header`、`is_speaking`、`is_finished`。
- *二进制帧* = 原始 PCM 字节。这是唯一的音频传输路径 —— 不支持把 base64 音频放进 JSON 文本帧。
- `chunk_size` 必须是长度为 3 且 `chunk_size[1] != 0` 的数组（默认 `5,10,5`）；且只在首条消息时生效 —— 那时 `FunTpassOnlineInit` 才创建在线流。
- **`seq_header`（实时帧序号）**：首条控制消息里带 `"seq_header": true` 表示该连接启用帧头。此后的每个二进制帧前面带 **4 字节大端 uint32 序号**：`[seq:4B][PCM]`。服务端剥掉帧头后再累积 PCM，并把**收到该段音频时的序号原样带回**下行 JSON 的 `online_seq` 字段。
  - 不带 `seq_header` 的老客户端完全不受影响 —— 服务端不剥头、不回 `online_seq`，响应字节与改动前一致。
  - 开关一旦开启就不再关闭：中途关闭会把帧头当成 PCM 污染音频。
  - 帧头剥离必须在 PCM 累积**之前**做，否则头字节会混进 800×2 的切块边界里把识别搞坏。
- `hotwords` 传的是**字符串**：能解析成 JSON 对象 → 当作 FST 热词映射表；否则 → 当作空格分隔的 NN 热词列表。两条路径永远都会执行，并与服务端的 `--hotword` 文件合并。
- `is_speaking: false` 或 `is_finished: true` 表示一句话结束，剩余缓冲区会以 `is_final = true` flush。

**服务端 → 客户端**（JSON 文本帧）

字段：`text`、`mode`（只有 `2pass-online` / `2pass-offline` 两个取值 —— 即便客户端请求的是 `mode: "online"`，服务端回帧的 `mode` 仍是 `2pass-online`）、`slice_type`（`0` = 句子开始，`1` = 识别中，`2` = 句子结束）、`index`（句子计数器，句末自增）、`online_seq`（实时帧序号，仅在客户端协商了 `seq_header` 时出现）、`timestamp`（毫秒）、`start_time` / `end_time`（仅离线结果带）、`stamp_sents`、`wav_name`、`is_final`。

**`index` 和 `online_seq` 是两回事，别搞混**：`index` 是**句子**计数器（离线结果出来时 +1），`online_seq` 是**音频帧**序号（客户端发什么服务端就回什么）。两者互不影响。

关键行为：

- **离线结果**（`mode: "2pass-offline"`）会在同一帧里**覆盖** `text`，所以客户端读 `text` 时先看到在线假设、随后被离线结果修正。
- `mode: "online"` 不会输出 `2pass-offline` 文本，但在最后一个 chunk 仍会推进 `index` 并复位 `is_sentence_started`，保证下一句话以 `slice_type: 0` 开始。
- `wav_format` 不是 `pcm`/`PCM` 时，会返回 `"ERROR. Real-time transcription service ONLY SUPPORT PCM stream."`。
