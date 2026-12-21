#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
副屏（双屏时）或唯一屏幕（单屏时）的电源开关 —— 通过 DDC/CI 给显示器发电源指令。
不限品牌：按 EDID 身份与系统显示器列表匹配目标屏幕。
用法: screen_power.py toggle|on|off|status
"""
import ctypes, time, sys
from ctypes import *

iokit = CDLL("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_GLOBAL)
cg    = CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_GLOBAL)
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

class CGPoint(Structure):
    _fields_ = [("x", c_double), ("y", c_double)]

class CGSize(Structure):
    _fields_ = [("width", c_double), ("height", c_double)]

class CGRect(Structure):
    _fields_ = [("origin", CGPoint), ("size", CGSize)]

cg.CGMainDisplayID.restype = c_uint32
cg.CGGetActiveDisplayList.argtypes = [c_uint32, POINTER(c_uint32), POINTER(c_uint32)]
cg.CGDisplayBounds.argtypes = [c_uint32]
cg.CGDisplayBounds.restype = CGRect
cg.CGDisplayVendorNumber.argtypes = [c_uint32]
cg.CGDisplayVendorNumber.restype = c_uint32
cg.CGDisplayModelNumber.argtypes = [c_uint32]
cg.CGDisplayModelNumber.restype = c_uint32
cg.CGDisplaySerialNumber.argtypes = [c_uint32]
cg.CGDisplaySerialNumber.restype = c_uint32


def target_display():
    """双屏时取副屏（非主屏、从左到右第一块）；只有一块屏时就是它自己。"""
    n = c_uint32(0)
    arr = (c_uint32 * 16)()
    cg.CGGetActiveDisplayList(16, arr, byref(n))
    ids = list(arr[:n.value])
    ids.sort(key=lambda i: cg.CGDisplayBounds(i).origin.x)
    main = cg.CGMainDisplayID()
    for i in ids:
        if i != main:
            return i
    return ids[0] if ids else None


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


def edid_identity(av):
    """返回 (厂商ID, 型号ID, 序列号)，均来自显示器 EDID。"""
    b = (c_ubyte * 128)()
    sky.IOAVServiceReadI2C(av, 0x50, 0, b, 128)
    vendor = (b[8] << 8) | b[9]
    product = (b[11] << 8) | b[10]
    serial = b[12] | (b[13] << 8) | (b[14] << 16) | (b[15] << 24)
    return vendor, product, serial


def find_target():
    tid = target_display()
    if tid is None:
        return None
    tv = cg.CGDisplayVendorNumber(tid) & 0xFFFF
    tp = cg.CGDisplayModelNumber(tid) & 0xFFFF
    ts = cg.CGDisplaySerialNumber(tid)

    found = []
    for s in services("DCPAVServiceProxy"):
        av = sky.IOAVServiceCreateWithService(None, s)
        if av:
            found.append((av, edid_identity(av)))

    same_model = None
    for av, (v, p, ser) in found:
        if v == tv and p == tp:
            if ts and ser == ts:
                return av
            if same_model is None:
                same_model = av
    if same_model is not None:
        return same_model

    # 兜底：EDID 匹配不上时，实际探测 VCP 0xD6，排除主屏后取第一块能响应的
    responsive = [(av, ide) for av, ide in found if get_vcp(av, 0xD6) is not None]
    if len(responsive) <= 1:
        return responsive[0][0] if responsive else None
    mid = cg.CGMainDisplayID()
    mv, mp, ms = (cg.CGDisplayVendorNumber(mid) & 0xFFFF,
                  cg.CGDisplayModelNumber(mid) & 0xFFFF,
                  cg.CGDisplaySerialNumber(mid))
    for av, (v, p, ser) in responsive:
        if not (v == mv and p == mp and (ms == 0 or ser == ms)):
            return av
    return responsive[0][0]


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
    av = find_target()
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
