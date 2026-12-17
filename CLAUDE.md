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

## 国产化镜像（银河麒麟 V10 SP3 / arm64）

`src/websocket/docker/Dockerfile.kylin` 是**银河麒麟**版本，基于「银河麒麟高级服务器操作系统 V10 SP3」，目标架构 **aarch64**（鲲鹏 / 飞腾）。是当前唯一的国产化交付方案（openEuler 版已移除）。

### 与 Ubuntu 版的差异

| 项 | Ubuntu 版 | 银河麒麟版 |
|---|---|---|
| 基础镜像 | `ubuntu:26.04`（公开） | **需自建**（见下），或用贵方授权的 SWR 镜像 |
| 发行版版本 | 26.04 | V10 SP3 |
| glibc | 2.39 | **2.28 → 覆盖升级为 2.43**（Fedora 44，安全扫描整改） |
| gcc / libstdc++ | 13.3 → `GLIBCXX_3.4.32` | **7.3.0 → `GLIBCXX_3.4.24`** |
| OpenSSL | 自编 3.6.1（`libssl.so.3`） | **Fedora 44 的 3.5.5（`libssl.so.3`）** |
| Dockerfile 阶段 | base / builder / runtime | **单阶段 runtime**（基座里没有 dnf/rpm） |
| 运行时闭包 | — | **约 73 包**（dnf 实装 79 → `rpm -e` 掉 6 个 python*/krb5-libs/libtirpc/libnsl2） |
| 包管理命令 | dpkg | **无 rpm/dnf**；清单在 `/usr/share/kylin-packages.txt` |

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

所以 `src/websocket/docker/build-kylin-base.sh` 用「引导容器 + `dnf --installroot`」把麒麟的包装进一个空目录，`docker import` 成基础镜像。引导容器只是用来跑 dnf（默认用公开的 `openeuler/openeuler:20.03-lts` —— 选它是因为它的 rpm 4.15.1 用 bdb 后端，与麒麟一致，详见下方坑 6）—— 因为 `--installroot` 与引导容器自身文件系统隔离，装进 rootfs 的仍然是麒麟自己的 glibc 2.28。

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

> 反过来，`Dockerfile.kylin` 现在**不装任何包**（运行基座里连 dnf 都没有），
> `ca-certificates` / `libstdc++` / `libgcc` / `openssl-libs` / `alsa-lib` 都由
> `build-kylin-base.sh` 的 `PACKAGE_SET=runtime` 直接装进基座，所以那里不需要回退。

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

### 安全扫描整改：删掉用不到的、升级用得到的

扫描器在原镜像上报了 7 个组件风险。**麒麟 V10 SP3 的 base + updates 两个通道里这些包已经是最新的**
（拿到 primary_db 元数据后逐包核对过，没有任何更高版本，也没有 V10SP4/V11 通道），
所以只能「删除 + 跨发行版覆盖」：

| 包 | 原版本 | 处理 |
|---|---|---|
| `unbound-libs` | 1.11.0-22.ky10 | 删除 —— 未安装（链 `rpm → gnupg2 → gnutls`，rpm 不在 runtime 里） |
| `krb5-libs` | 1.18.2-23.p01.ky10 | 删除 —— 被传递依赖拉进来，装完 `rpm -e` |
| `glibc-all-langpacks` | 2.28-88.p26.ky10 | 删除 —— 未安装（麒麟 `glibc-common` 已提供 `glibc-langpack`） |
| `python3` | 3.7.9-44.ky10 | 删除 —— 被传递依赖拉进来，装完 `rpm -e` |
| `glibc` | 2.28 | 覆盖升级 → Fedora 44 的 **2.43**（要求 ≥ 2.42） |
| `glibc-common` | 2.28 | 覆盖升级 → Fedora 44 的 **2.43**（要求 ≥ 2.39） |
| `openssl-libs` | 1.1.1f | 覆盖升级 → Fedora 44 的 **3.5.5**（要求 `[3.5.5,3.6.0)`） |

关键实现点（都是踩坑总结）：

* **`PACKAGE_SET=builder|runtime`**：`runtime` 只装运行期闭包。
  但注意：**python3 / krb5-libs 不是「不装就没有」—— 它们会被传递依赖拖进来**。
  CI 第一次跑 runtime 基座时暴露的链（**文件依赖也算 requires**，元数据里在
  `files` 表而不在 `provides` 表，所以纯按 capability 搜是搜不到的）：
  ```
  openssl-libs（麒麟版，强制 requires）-> crypto-policies
  crypto-policies --requires--> /usr/bin/python3      ← 元凶
  python3 --requires--> libnsl2 + libtirpc
  libtirpc --requires--> krb5-libs（libkrb5.so.3 等）
  ```
  所以 dnf 实际会装 **79** 个包；随后用 `rpm --root=/out -e --nodeps --noscripts`
  精确卸掉 `python*` / `krb5-libs` / `libtirpc` / `libnsl2`（共 6 个），剩 **73** 个。
  `--nodeps` 是必须的（`crypto-policies` 的 requires 里仍写着 `/usr/bin/python3`）；
  `crypto-policies` 本身保留 —— 它提供的 `/etc/crypto-policies/**` 仍被 OpenSSL 3 读取。
* **`--oldpackage` 必须有**：麒麟的 `openssl-libs` 带 **epoch 1**（`1:1.1.1f-15.p37.ky10`），
  Fedora 的 epoch 是 0 —— 不写这个开关，`rpm -U` 会认为 `3.5.5 < 1:1.1.1f` 并拒绝安装。
* **`--nodeps` 必须有**：Fedora 的 requires 里有 `filesystem(unmerged-sbin-symlinks)`
  这类麒麟没有的 capability；麒麟是 usrmerge 布局，实际文件路径完全对得上
  （`/usr/lib64/libc.so.6`、`/usr/lib/ld-linux-aarch64.so.1`）。
* **覆盖后要 `chroot /out /usr/bin/ldconfig`**：否则 `/etc/ld.so.cache` 还指向 `libc-2.28.so`。
* **`/etc/nsswitch.conf` 要先备份**：麒麟的 glibc 包带它，Fedora 的 glibc 不带，`rpm -U` 会把它删掉。
* **运行镜像里没有 rpm/dnf**：rpm 自身链 `libcrypto.so.1.1`，OpenSSL 升到 3 之后就废了。
  所以包清单在构建时写进 `/usr/share/kylin-packages.txt`（`rpm --root=/out -qa --qf`），
  `/var/lib/rpm/Packages`（bdb）保留给扫描器读。**CI 的断言一律读这份清单，不再调 `rpm`**。
* **`coreutils` 的 7 个二进制会失效**：`md5sum` / `sha*sum` / `sort` 链 `libcrypto.so.1.1`；
  其余 98 个可用。**容器内的脚本别用 `sort`**（宿主机上的 `sort` 不受影响）。
* **Fedora 44 而不是 43/45**：43 的 openssl 是 3.5.1（差一点不达标），45 是 4.0.3（太激进）。

### 麒麟版为什么 OpenSSL 要「从源码编一份」而不是用 Fedora 的包

运行镜像的 `openssl-libs` 已经是 3.5.5（`libssl.so.3`），所以二进制必须链
`libssl.so.3`。**但编译阶段不能用 Fedora 预编译的那份 .so**（连续踩了两层）：

1. `.relr.dyn`（SHT_RELR，RELR 压缩相对重定位）——

   ```
   /usr/bin/ld: /opt/ssl3/usr/lib64/libcrypto.so: unknown type [0x13] section `.relr.dyn'
   /usr/bin/ld: /opt/ssl3/usr/lib64/libcrypto.so: error adding symbols: file in wrong format
   ```

   它的**输入支持是 binutils 2.38 才加的**，麒麟 V10 SP3 只有 **binutils 2.34**
   （源里最高也是 2.34，且没有 lld / mold，换链接器这条路走不通）。

2. 更要命的是 glibc 符号版本 —— Fedora 44 是按 glibc 2.4x 编的，麒麟 builder
   只有 **glibc 2.28**：

   ```
   undefined reference to `__isoc23_strtoul@GLIBC_2.38'
   undefined reference to `pthread_join@GLIBC_2.34'
   undefined reference to `dlopen@GLIBC_2.34'
   ...（glibc 2.33 起的 stat/fstat，2.34 起并进 libc 的 pthread_* / dl*）
   ```

**最终做法**：在 builder 里**用麒麟自己的 gcc 7.3 + glibc 2.28 从源码编 OpenSSL 3.5.5**
到 `/opt/ssl3`（`./Configure linux-aarch64 --prefix=/opt/ssl3 --libdir=lib
shared no-tests no-docs no-apps` + `make` + `make install_sw`）。
- 版本与运行镜像的 `openssl-libs 3.5.5` **完全相同** → 符号版本节点
  （`OPENSSL_3.0.0` / `3.2.0` / `3.3.0` / `3.4.0` / `3.5.0`）对得上，
  运行期能加载 Fedora 那份 `libssl.so.3`；
- 产物只依赖 `GLIBC_2.17` 之类的低版本符号，能往运行镜像里搬；
- 这也和 Ubuntu 流水线一致（那边同样是源码编 OpenSSL）。
- 源码 tarball 由 workflow 的「Download OpenSSL 3.5.5 source」步骤下到工作区，
  `docker run -v "$PWD:/src"` 后在容器里 `/src/openssl-3.5.5.tar.gz`。
- 需要 `perl-Text-Template`（OpenSSL 的 Configure 硬依赖，麒麟 base 源有
  `1.53-4.ky10`），顺带装了 `perl-IPC-Cmd`。

> **附带知识（供以后参考）**：如果想直接解 Fedora 的 rpm 拿头文件/库，
> `rpm -i --root=/opt/ssl3` 会被麒麟 rpm 的 **IMA 事务插件**拦死
> （`%__transaction_ima` = `%{__plugindir}/ima.so`，容器里写不了 `security.ima`）：
> ```
> error: ima: could not apply signature on '...': Operation not permitted
> error: Plugin ima: hook fsm_file_prepare failed
> error: unpacking of archive failed ... cpio: (error 0x2)
> ```
> 麒麟 rpm 4.15.1 **不支持 `--noplugins`**；绕过办法是
> `rpm2cpio X.rpm | cpio -idmu --quiet`（不走 rpm 事务/不加载插件）。
> 另外 `.relr.dyn` 段可以用一个小脚本把 `sh_type` 改成 `SHT_PROGBITS`
> 并清掉 `SHF_ALLOC` 来「中性化」，老 ld 就能读（本地用 binutils 2.34 编的 ld +
> `gcc -shared -fPIC -Wl,-z,pack-relative-relocs` 造的库验证过）。
> 但 glibc 2.28 的 ABI 差距没法用这个方法绕，所以最终走源码编译。
>
> 注意：**IMA 那个坑只在 builder（麒麟 rpm）里出现**。`build-kylin-base.sh`
> 里那次 `rpm --root=/out -U ...` 跑在 openEuler 20.03 引导容器里，
> 那个 rpm 不带 IMA 插件，不受影响。

**OpenSSL 头文件必须自己加 `-I`**：项目的
`src/websocket/bin/CMakeLists.txt` 只在 `if(WIN32)` 分支里写了
`include_directories(${OPENSSL_ROOT_DIR}//include)` /
`link_directories(${OPENSSL_ROOT_DIR}/lib)`，Linux 上并没有把
`OPENSSL_INCLUDE_DIR` 加进 include 路径 —— 以前能编过是因为装了麒麟的
`openssl-devel`（头文件在 `/usr/include`），现在为了链 `libssl.so.3` 故意不装它。
所以 CI 的 `CMAKE_CXX_FLAGS` 里带了
`-I /opt/ssl3/include -L/opt/ssl3/lib -Wl,-rpath-link,/opt/ssl3/lib`。

**老 CMake 认不出 OpenSSL 3.x 的版本号**：麒麟自带 cmake 3.16.5 的 FindOpenSSL
只会解析 `# define OPENSSL_VERSION_NUMBER 0x...` 这种单行字面量，而 OpenSSL 3.x
把它写成了多行表达式（`((OPENSSL_VERSION_MAJOR<<28) | ...)`）→ 正则匹配不到 →
`list(GET ... 0 ...)` 报 `list GET given empty list`。所以编译前把
`/opt/ssl3/include/openssl/opensslv.h` 里那段 sed 成一行
`# define OPENSSL_VERSION_NUMBER 0x30505000L`（3.5.5 → `MNNFFPPS` 布局）。

### `set -o pipefail` 下的 `| head -N` 会 SIGPIPE（踩过，退出码 141）

容器脚本是 `bash -euxo pipefail -c '...'`。写
`chroot /out /usr/bin/ldd --version 2>&1 | head -1` 会挂：

```
ldd (GNU libc) 2.43
Error: Process completed with exit code 141.
```

`ldd --version` 输出多行，`head -1` 读一行就关管道 → ldd 收到 SIGPIPE（141）→
`pipefail` 把整条管道判为失败 → `set -e` 中止脚本。
**修法**：改用 `sed -n 1p`（sed 会读完整个输入，不会提前关管道）。
同理 CI 编译步骤里的 `ldd "$BIN" | head -20` 也改成了 `sed -n 1,20p`。
（在 `/bin/sh -c` 或没有 `pipefail` 的 `set -eu` 脚本里，`| head -1` 是安全的 ——
返回值看最后一个命令。差别就在 `pipefail`。）

TLS 由 websocketpp 0.8.2 提供，只用到 `SSL_set_tlsext_host_name`（OpenSSL 1.0.2+ 就有）。

### 麒麟版的 ABI 约束

麒麟是 gcc 7.3.0 / glibc 2.28，比 Ubuntu 版低得多，断言上限随之收紧：

```
check_le "$MAXG" "2.28"  "GLIBC_"
check_le "$MAXX" "3.4.24" "GLIBCXX_"
```

预编译的 ONNX Runtime 1.17.1 只需 `GLIBC_2.16` / `GLIBCXX_3.4.19`，在麒麟的基线之上 ✅。

项目本身只用 C++14（`CMAKE_CXX_STANDARD 14`），全仓库无 `std::filesystem` / `std::optional` / `std::string_view` / `if constexpr` 等 GCC 8+ 特性 —— gcc 7.3.0 可正常编译。

> 已知短板：镜像里没有 Python、CI 也没挂载模型，所以 `test-image-e2e` 目前是空跑（服务端启动即退出，脚本用 `|| true` 吞掉了失败），检测不到运行时回归。真正的兜底是 `test-image` 里的 `--help` 冒烟测试（exec 时会解析整个 `DT_NEEDED` 闭包）和上面的工具链断言。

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

### 龙芯 LoongArch64 尚未支持

如果目标 CPU 包含龙芯，本方案不适用，阻塞点有四个：Microsoft 不提供 LoongArch64 的 ONNX Runtime 预编译二进制；仓库里的 ffmpeg 只有 linux64/linuxarm64；Dockerfile 的 OpenSSL Configure 目标只映射了 x86_64/aarch64；CI 没有 LoongArch runner（只能 QEMU 模拟，编 ORT 极慢）。

### 冒烟测试断言踩过的坑

> **注意（现状已变）**：运行镜像里现在**没有 `rpm` 命令**了（安全扫描整改后包
> 管理器不再安装），下面的 `rpm -qa` 相关写法是**历史记录**。现在的断言从
> `/usr/share/kylin-packages.txt`（构建时用 `rpm --root=/out -qa --qf` 写入镜像）
> 读包清单，再用 `sed -E 's/-[0-9].*$//'` 取纯包名做匹配 —— 同样的「必须取纯包名」
> 道理仍然成立，见上面「安全扫描整改」一节。


**1. `elfutils` / `pkgconf` 不是编译工具链，不该进黑名单。**
首次构建在 `test-image-kylin` 的「无编译工具链」断言上失败：

```
Error: compiler toolchain found in the runtime image:
  pkgconf-1.7.3-2.ky10.aarch64
  elfutils-0.180-15.p04.ky10.aarch64
```

元数据实证结论：

| 包 | 为什么必须留 |
|---|---|
| `elfutils` | **麒麟 rpm 的硬依赖**。`rpm-libs-4.15.1-37.p02.se.01.ky10` 的 requires 含 `libdw.so.1(ELFUTILS_0.159)(64bit)` / `libelf.so.1()(64bit)` / `libelf.so.1(ELFUTILS_1.0)(64bit)`，全部由 elfutils provides。移除它 rpm 本身失效 —— 连断言自己的 `rpm -qa` 都跑不起来 |
| `pkgconf` | pkg-config 的实现，实测只有 4 个 requires（纯 libc），不含任何编译器 |

**修法**：从黑名单移除这两个，但 `pkgconf-m4`（m4 宏文件）仍保留，
`*-devel` 也照旧会被拦 —— 真正的开发包一个都跑不掉。

**2. `rpm -qa` 输出的是 NEVRA，`-devel$` 在上面完全失效。**
这是个更隐蔽的问题：断言第二条用 `grep -E -- '-devel$' /tmp/rpm.txt`，
但 `rpm -qa` 输出的是 `name-version-release.arch`：

```
openssl-devel-1.1.1f-15.p37.ky10.aarch64   <- 不以 -devel 结尾
```

所以这条守卫**匹配不到任何包**，等于形同虚设 —— 哪天有 `-devel` 包被拖进
运行镜像，CI 也不会报警。

**修法**：额外用 `rpm -qa --qf '%{NAME}\n'` 取纯包名，断言基于纯包名：

```bash
docker run --rm --platform linux/arm64 \
  --entrypoint rpm "$KY_IMAGE" -qa --qf '%{NAME}\n' > /tmp/rpm-names.txt
bad="$(grep -E '^(gcc|...)' /tmp/rpm-names.txt | grep -vE '^libgcc' || true)"
devel="$(grep -E -- '-devel$' /tmp/rpm-names.txt || true)"
```

> Ubuntu 那条线**不受影响**：它用 `dpkg -l` + `awk '$1=="ii"{print $2}'`
> 取的本来就是包名字段。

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
