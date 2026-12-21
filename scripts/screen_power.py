#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
副屏（飞利浦 PHL 256P1）电源开关 —— 通过 DDC/CI 给显示器发电源指令。
用法: screen_power.py toggle|on|off|status
"""
import ctypes, time, sys
from ctypes import *

iokit = CDLL("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_GLOBAL)
sky   = CDLL("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_GLOBAL)

iokit.IOServiceMatching.restype = c_void_p
iokit.IOServiceMatching.argtypes = [c_char_p]
iokit.IOServiceGetMatchingServices.restype = c_uint32
iokit.IOServiceGetMatchingServices.argtypes = [c_uint32, c_void_p, POINTER(c_uint32)]
iokit.IOIteratorNext.restype = c_uint32
iokit.IOIteratorNext.argtypes = [c_uint32]
sky.IOAVServiceCreateWithService.restype = c_void_p
sky.IOAVServiceCreateWithService.argtypes = [c_void_p, c_uint32]
sky.IOAVServiceReadI2C.restype = c_uint32
sky.IOAVServiceReadI2C.argtypes = [c_void_p, c_uint32, c_uint32, c_void_p, c_uint32]
sky.IOAVServiceWriteI2C.restype = c_uint32
sky.IOAVServiceWriteI2C.argtypes = [c_void_p, c_uint32, c_uint32, c_void_p, c_uint32]

PHILIPS_VENDOR = 0x410C


def services(cls):
    m = iokit.IOServiceMatching(cls.encode())
    it = c_uint32(0)
    kr = iokit.IOServiceGetMatchingServices(0, m, byref(it))
    out = []
    if kr != 0:
        return out
    while True:
        s = iokit.IOIteratorNext(it)
        if s == 0:
            break
        out.append(s)
    return out


def vendor(av):
    b = (c_ubyte * 128)()
    sky.IOAVServiceReadI2C(av, 0x50, 0, b, 128)
    return (b[8] << 8) | b[9]


def find_philips():
    for s in services("DCPAVServiceProxy"):
        av = sky.IOAVServiceCreateWithService(None, s)
        if av and vendor(av) == PHILIPS_VENDOR:
            return av
    return None


def get_vcp(av, feat, tries=4, delay=0.10):
    resp = (c_ubyte * 12)()
    for _ in range(tries):
        req = [0x82, 0x01, feat, 0]
        req[3] = 0x82 ^ 0x01 ^ feat
        sky.IOAVServiceWriteI2C(av, 0x37, 0x51, (c_ubyte * 4)(*req), 4)
        time.sleep(delay)
        sky.IOAVServiceReadI2C(av, 0x37, 0x51, resp, 12)
        if resp[0] == 0x6E:
            return (resp[8] << 8 | resp[9])
        time.sleep(delay)
    return None


def set_vcp(av, feat, val):
    data = [0x84, 0x03, feat, (val >> 8) & 0xFF, val & 0xFF, 0]
    data[5] = 0x84 ^ 0x03 ^ feat ^ data[3] ^ data[4]
    return sky.IOAVServiceWriteI2C(av, 0x37, 0x51, (c_ubyte * 6)(*data), 6)


def main():
    mode = sys.argv[1] if len(sys.argv) > 1 else "toggle"
    av = find_philips()
    if not av:
        sys.exit(2)
    if mode == "status":
        print(get_vcp(av, 0xD6))
        return
    if mode == "on":
        set_vcp(av, 0xD6, 0x01)
        return
    if mode == "off":
        set_vcp(av, 0xD6, 0x04)
        return
    # toggle
    cur = get_vcp(av, 0xD6)
    if cur == 1:          # 当前是开 -> 关
        set_vcp(av, 0xD6, 0x04)
    else:                 # 待机/读不到 -> 开
        set_vcp(av, 0xD6, 0x01)


if __name__ == "__main__":
    main()
