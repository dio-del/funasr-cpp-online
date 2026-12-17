#!/usr/bin/env python3
"""把 ELF 里的 SHT_RELR(0x13) 段「中性化」，让不认识 RELR 的老 ld 也能读它。

背景（CI 实测踩过）：
    麒麟 V10 SP3 带的 binutils 是 2.34，而 SHT_RELR（压缩相对重定位，段类型
    0x13）的**输入支持**是 binutils 2.38 才加的。Fedora 44 的 libssl.so.3 /
    libcrypto.so.3 恰好带 `.relr.dyn` 段，于是麒麟的 ld 在链接时直接报：

        /usr/bin/ld: /opt/ssl3/usr/lib64/libcrypto.so: unknown type [0x13]
                      section `.relr.dyn'
        /usr/bin/ld: /opt/ssl3/usr/lib64/libcrypto.so: error adding symbols:
                      file in wrong format

    做法：改**链接期副本**（/opt/ssl3，不是运行镜像里的库）里 `.relr.dyn`
    段的 sh_type -> SHT_PROGBITS(1)，并清掉 SHF_ALLOC 标志。这样 bfd 会把它
    当普通非分配段跳过，而动态符号表 / 版本信息全都不动，链接结果里的
    DT_NEEDED 仍然是 libssl.so.3（Fedora 的 SONAME）。

    未经修改的原始库仍在运行镜像里，由 Fedora 的 glibc 2.43 正常加载
    （glibc 2.36+ 原生支持 DT_RELR）；本脚本只作用于**链接期副本**。

本地验证（binutils 2.34 的 ld + 带 RELR 的测试库）：
    改之前 -> /ld: ./libfoo.so: unknown type [0x13] section `.relr.dyn'
    改之后 -> 链接成功，输出里有 NEEDED libfoo.so，版本化符号正常解析

用法：python3 patch-elf-relr.py <elf-file> [...]
    支持传 symlink（会按 realpath 去重后再处理）。
"""
import os
import struct
import sys

SHT_RELR = 0x13
SHT_PROGBITS = 0x1
SHF_ALLOC = 0x2


def patch_one(path):
    """返回 (patched_sections, had_relr)。"""
    data = bytearray(open(path, 'rb').read())
    if data[:4] != b'\x7fELF':
        print(f'skip (not ELF): {path}')
        return [], False
    if data[4] != 2:
        print(f'skip (not ELF64): {path}')
        return [], False

    e_shoff = struct.unpack_from('<Q', data, 0x28)[0]
    e_shentsize = struct.unpack_from('<H', data, 0x3a)[0]
    e_shnum = struct.unpack_from('<H', data, 0x3c)[0]
    e_shstrndx = struct.unpack_from('<H', data, 0x3e)[0]
    if e_shoff == 0 or e_shnum == 0:
        print(f'skip (no section headers): {path}')
        return [], False

    shstr_off = e_shoff + e_shstrndx * e_shentsize
    shstr_data_off = struct.unpack_from('<Q', data, shstr_off + 0x18)[0]

    patched, had_relr = [], False
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        sh_type = struct.unpack_from('<I', data, off + 4)[0]
        if sh_type != SHT_RELR:
            continue
        had_relr = True
        sh_flags = struct.unpack_from('<Q', data, off + 8)[0]
        sh_name = struct.unpack_from('<I', data, off)[0]
        name = data[shstr_data_off + sh_name:].split(b'\0', 1)[0].decode(
            'utf-8', 'replace')
        struct.pack_into('<I', data, off + 4, SHT_PROGBITS)
        struct.pack_into('<Q', data, off + 8, sh_flags & ~SHF_ALLOC)
        patched.append(name)

    if patched:
        with open(path, 'r+b') as f:
            f.write(bytes(data))
    return patched, had_relr


def main(paths):
    seen = set()
    total = 0
    for p in paths:
        real = os.path.realpath(p)
        if real in seen or not os.path.isfile(real):
            continue
        seen.add(real)
        patched, had_relr = patch_one(real)
        if patched:
            print(f'patched {p} -> {real}: {patched}')
            total += 1
        elif had_relr:
            print(f'WARN: {real} 有 SHT_RELR 但未能改写')
        else:
            print(f'no SHT_RELR: {real}')

    # 复核：所有文件都不应再有 SHT_RELR
    left = []
    for real in seen:
        data = open(real, 'rb').read(64)
        if data[:4] != b'\x7fELF':
            continue
        buff = open(real, 'rb').read()
        e_shoff = struct.unpack_from('<Q', buff, 0x28)[0]
        e_shentsize = struct.unpack_from('<H', buff, 0x3a)[0]
        e_shnum = struct.unpack_from('<H', buff, 0x3c)[0]
        for i in range(e_shnum):
            off = e_shoff + i * e_shentsize
            if struct.unpack_from('<I', buff, off + 4)[0] == SHT_RELR:
                left.append(real)
                break
    if left:
        print(f'ERROR: 仍有文件带 SHT_RELR: {left}')
        return 1
    print(f'==> 共改写 {total} 个文件，全部复核通过（无 SHT_RELR 残留）')
    return 0


if __name__ == '__main__':
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1:]))
