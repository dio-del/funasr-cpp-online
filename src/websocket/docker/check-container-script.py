#!/usr/bin/env python3
"""审计 build-kylin-base.sh 里嵌在 `bash -c '...'` 中的容器脚本。

`bash -n` 查不出下面这两类问题，所以单独拎出来检查：

1. **未转义的单引号**。容器脚本被外层单引号包裹，脚本内部一旦出现未转义的
   `'`（正确写法是 `'\\''`），外层引号会提前闭合 —— 之后的文本被外层 shell
   当成命令解析。实测表现：sed 表达式里的 `|` 被当成管道，报
   `%{_var}: command not found` / `/var: Is a directory`，容器脚本本身也拿不到
   `$1`（`bash: line 2: $1: unbound variable`），退出码 127。

2. **写 stdout 的语句**。rootfs 的 tar 流独占 stdout，任何没重定向到 stderr
   的日志都会污染 tar 数据，导致 `docker import` 失败。

用法：python3 src/websocket/docker/check-container-script.py [脚本路径]
"""
import re
import sys

path = (sys.argv[1] if len(sys.argv) > 1
        else 'src/websocket/docker/build-kylin-base.sh')
text = open(path, encoding='utf-8').read()

start = text.find("bash -euxo pipefail -c '")
end = text.find("\n  ' _ ", start)
if start < 0 or end <= start:
    sys.exit(f'错误: 在 {path} 里找不到容器脚本边界（bash -c \'...\'）')
body = text[start + len("bash -euxo pipefail -c '"):end]
lines = body.split('\n')

problems = []

# ---- 1. 单引号转义 ----
quote_bad = []
for n, line in enumerate(lines, 1):
    if "'" in line.replace("'\\''", ""):   # 去掉已正确转义的
        quote_bad.append((n, line.strip()))
if quote_bad:
    problems.append('未转义的单引号（会破坏外层 bash -c \'...\'）')
    print(f'❌ {len(quote_bad)} 行含未转义单引号：')
    for n, l in quote_bad:
        print(f'   L{n}: {l[:100]}')
else:
    print(f'✅ 单引号转义检查通过（{len(lines)} 行）')

# ---- 2. stdout 纯净度 ----
SKIP = ('cat >', 'tar ', 'mkdir', 'rm ', 'dnf_opts=', 'KY_BE=', 'KY_BP=',
        'BE=', 'BP=', 'case', 'esac', 'bdb)', 'ndb)', 'sqlite)', '*)',
        'if ', 'fi', 'else', 'elif', 'then', 'cd ', 'chroot', 'command -v')
out_bad = []
for n, line in enumerate(lines, 1):
    st = line.strip()
    if not st or st.startswith('#') or st.startswith(SKIP):
        continue
    if st.startswith(('dnf ', 'rpm ', 'echo', 'cat ', 'grep ', 'ls ',
                      'sed ', 'printf ')):
        block, k = st, n - 1
        while block.rstrip().endswith('\\') and k + 1 < len(lines):
            k += 1
            block += ' ' + lines[k].strip()
        # 安全写法两种：重定向到 stderr（>&2），或者重定向到**文件**
        # （`> /path/to/file`）—— 后者不会碰 stdout。
        to_file = re.search(r'>\s*[^&\s]', block)
        if '>&2' not in block and not to_file:
            out_bad.append((n, block))
if out_bad:
    problems.append('写 stdout 的语句（会污染 tar 流）')
    print(f'❌ {len(out_bad)} 条语句未重定向到 stderr：')
    for n, b in out_bad:
        print(f'   L{n}: {b[:100]}')
else:
    print('✅ stdout 纯净度检查通过（除 tar 流外全部 >&2）')

sys.exit(1 if problems else 0)
