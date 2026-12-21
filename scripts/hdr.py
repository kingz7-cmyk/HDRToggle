#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
HDR 一键开关（纯系统接口，无需图形界面、无需辅助功能权限）

原理：调用 macOS 私有 SkyLight 框架里的
      CoreDisplay_Display_SetHDRModeEnabled / IsHDRModeEnabled
      效果等同于「系统设置 → 显示器 → 高动态范围」那个开关。

用法：
  ./hdr.py status            查看各显示器 HDR 状态
  ./hdr.py on   [目标]       打开 HDR
  ./hdr.py off  [目标]       关闭 HDR
  ./hdr.py toggle [目标]     切换

目标（可省略，默认 all）：
  all    所有显示器
  main   主显示器
  0/1/.. 按状态列表里的序号

示例：
  ./hdr.py on            # 两台都开 HDR（看 HDR 片用）
  ./hdr.py off           # 两台都关 HDR（SDR 剪辑用）
  ./hdr.py toggle main   # 只切主显示器
"""
import ctypes
import sys

def _load_sky():
    candidates = [
        "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
        "/System/Library/PrivateFrameworks/CoreDisplay.framework/CoreDisplay",
    ]
    for p in candidates:
        try:
            h = ctypes.CDLL(p, mode=ctypes.RTLD_GLOBAL)
        except Exception:
            continue
        if hasattr(h, "CoreDisplay_Display_SetHDRModeEnabled"):
            return h
    raise SystemExit("找不到 HDR 接口（SkyLight / CoreDisplay 均不可用）")

sky = _load_sky()
cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")

sky.CoreDisplay_Display_SetHDRModeEnabled.argtypes = [ctypes.c_uint32, ctypes.c_bool]
sky.CoreDisplay_Display_SetHDRModeEnabled.restype = ctypes.c_int
sky.CoreDisplay_Display_IsHDRModeEnabled.argtypes = [ctypes.c_uint32]
sky.CoreDisplay_Display_IsHDRModeEnabled.restype = ctypes.c_bool


def active_displays():
    maxd = 16
    ids = (ctypes.c_uint32 * maxd)()
    cnt = ctypes.c_uint32()
    cg.CGGetActiveDisplayList(maxd, ids, ctypes.byref(cnt))
    return [ids[i] for i in range(cnt.value)], cg.CGMainDisplayID()


def label(did, main_id):
    return "ID %d%s" % (did, "（主显示器）" if did == main_id else "")


def hdr_on(did):
    return bool(sky.CoreDisplay_Display_IsHDRModeEnabled(did))


def set_hdr(did, on):
    return sky.CoreDisplay_Display_SetHDRModeEnabled(did, on)


def select_targets(target):
    ids, main_id = active_displays()
    if target in (None, "", "all"):
        return ids
    if target == "main":
        return [main_id]
    try:
        return [ids[int(target)]]
    except Exception:
        raise SystemExit("无效目标：%s（可用 all / main / 0..%d）" % (target, len(ids) - 1))


def main():
    argv = sys.argv[1:]
    cmd = argv[0] if argv else "status"
    target = argv[1] if len(argv) > 1 else "all"

    ids, main_id = active_displays()

    if cmd == "status":
        for d in ids:
            print("%s  HDR = %s" % (label(d, main_id), "开" if hdr_on(d) else "关"))
        return

    if cmd not in ("on", "off", "toggle"):
        raise SystemExit("未知命令：%s\n用法: hdr.py [status|on|off|toggle] [all|main|序号]" % cmd)

    for d in select_targets(target):
        if cmd == "on":
            set_hdr(d, True)
        elif cmd == "off":
            set_hdr(d, False)
        else:
            set_hdr(d, not hdr_on(d))
        print("%s  ->  HDR = %s" % (label(d, main_id), "开" if hdr_on(d) else "关"))


if __name__ == "__main__":
    main()
