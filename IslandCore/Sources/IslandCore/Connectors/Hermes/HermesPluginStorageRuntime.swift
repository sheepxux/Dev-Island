import Foundation

/// External storage is an enduring runtime boundary, not only an install-time
/// check. This uses Darwin's public statfs64 layout; statvfs omits noowners.
enum HermesPluginStorageRuntime {
    static let source = #"""
    def _storage_binding():
        root = os.path.dirname(os.path.realpath(_SOURCE))
        lexical = os.path.dirname(_SOURCE)
        record_path = os.path.join(os.path.dirname(root), "location.json")
        if not os.path.islink(lexical) and not os.path.lexists(record_path):
            return None
        record = _owned_file(record_path, 65536)
        if record is None:
            raise ValueError("inactive storage")
        def strict_object(pairs):
            result = {}
            for key, value in pairs:
                if key in result:
                    raise ValueError("inactive storage")
                result[key] = value
            return result
        binding = json.loads(record[0], object_pairs_hook=strict_object)
        if (binding.get("schema") != 1 or binding.get("connector") != "hermes"
                or type(binding.get("profile")) is not str or not binding["profile"].startswith("/")):
            raise ValueError("inactive storage")
        # Device numbers are reassigned when macOS restarts or remounts a
        # volume, so a recorded entry is identified by its inode; the volume
        # is pinned below by mount path, and by UUID in the App.
        def same_entry(info, expected):
            return type(expected) is dict and info.st_ino == expected.get("inode")
        def owned_directory(directory, expected):
            info = os.stat(directory, follow_symlinks=False)
            if (not stat.S_ISDIR(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077
                    or not same_entry(info, expected)):
                raise ValueError("inactive storage")
        owned_directory(root, binding["payload"])
        owned_directory(os.path.dirname(root), binding["base"])
        link = os.path.join(binding["profile"], "plugins", "dev-island")
        info = os.lstat(link)
        if (not stat.S_ISLNK(info.st_mode) or info.st_uid != os.getuid()
                or not same_entry(info, binding["link"])
                or os.readlink(link) != root):
            raise ValueError("inactive storage")
        # Only external installations need this macOS-specific boundary. No
        # shell, subprocess, mounts, dependencies or vendor imports occur.
        import ctypes
        from urllib.parse import unquote, urlparse
        class StatFS64(ctypes.Structure):
            _fields_ = [("bsize", ctypes.c_uint32), ("iosize", ctypes.c_int32),
                        ("blocks", ctypes.c_uint64), ("bfree", ctypes.c_uint64),
                        ("bavail", ctypes.c_uint64), ("files", ctypes.c_uint64),
                        ("ffree", ctypes.c_uint64), ("fsid", ctypes.c_int32 * 2),
                        ("owner", ctypes.c_uint32), ("kind", ctypes.c_uint32),
                        ("flags", ctypes.c_uint32), ("subtype", ctypes.c_uint32),
                        ("fstype", ctypes.c_char * 16), ("mount", ctypes.c_char * 1024),
                        ("source", ctypes.c_char * 1024), ("flags_ext", ctypes.c_uint32),
                        ("reserved", ctypes.c_uint32 * 7)]
        try:
            import platform
            machine = platform.machine().lower()
            if machine in ("arm64", "aarch64"):
                symbol = "fstatfs"
            elif machine == "x86_64":
                symbol = "fstatfs$INODE64"
            else:
                raise ValueError("inactive storage")
            native = getattr(ctypes.CDLL(None), symbol)
            native.argtypes = [ctypes.c_int, ctypes.POINTER(StatFS64)]
            native.restype = ctypes.c_int
            fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
            try:
                mount = StatFS64()
                if native(fd, ctypes.byref(mount)) != 0:
                    raise ValueError("inactive storage")
                opened = os.fstat(fd)
                if not same_entry(opened, binding["payload"]):
                    raise ValueError("inactive storage")
            finally:
                os.close(fd)
        except (AttributeError, OSError):
            raise ValueError("inactive storage") from None
        volume = binding["volume"]
        expected_mount = unquote(urlparse(volume["mountURL"]).path).rstrip("/")
        if (mount.flags & 0x00200000 or not mount.flags & 0x00001000
                or bytes(mount.mount).decode("utf-8").rstrip("/") != expected_mount):
            raise ValueError("inactive storage")
        return record[1], record[0]
    """#
}
