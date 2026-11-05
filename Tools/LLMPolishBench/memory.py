"""Darwin process accounting, without task ports or permission prompts.

rusage_info_v2 is the stable public layout in sys/resource.h. Footprint includes
Metal allocations that ps RSS can miss. Neither metric is added to MLX bytes.
"""
import ctypes
import os


class RUsageInfoV2(ctypes.Structure):
    _fields_ = [('uuid', ctypes.c_uint8 * 16)] + [(name, ctypes.c_uint64) for name in (
        'user_time', 'system_time', 'pkg_idle_wkups', 'interrupt_wkups', 'pageins',
        'wired_size', 'resident_size', 'phys_footprint', 'proc_start_abstime', 'proc_exit_abstime',
        'child_user_time', 'child_system_time', 'child_pkg_idle_wkups', 'child_interrupt_wkups',
        'child_pageins', 'child_elapsed_abstime', 'diskio_bytesread', 'diskio_byteswritten')]


libproc = ctypes.CDLL('/usr/lib/libproc.dylib', use_errno=True)
libproc.proc_pid_rusage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.c_void_p]
libproc.proc_pid_rusage.restype = ctypes.c_int


def snapshot(pid):
    info = RUsageInfoV2()
    if libproc.proc_pid_rusage(pid, 2, ctypes.byref(info)) != 0:
        code = ctypes.get_errno()
        raise OSError(code, os.strerror(code))
    return dict(rssBytes=info.resident_size, footprintBytes=info.phys_footprint)
