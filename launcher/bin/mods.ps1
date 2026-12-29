# ButterCream Portable Mod Manager Helper (VIper Framework + VISE + Native mods\)
# Dot-sourced by launcher.ps1 and run-game.ps1. Pure PowerShell 5.1 (.NET Framework 4.8).
# Strictly portable inside <LauncherRoot> - NEVER writes to $GameDir, %LOCALAPPDATA%\VIper, or HKCU\Environment.

# Note: do NOT set top-level $ErrorActionPreference = "Stop" here; run-game.ps1
# dot-sources this helper and requires "Continue" so native stderr (2>&1) from
# larp.exe does not abort launch with NativeCommandError / exit 1 (GH #16).

try { Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue } catch {}

function Ensure-BcModTools {
    if ("BcModTools" -as [type]) { return }
    try { Add-Type -AssemblyName System.Numerics -ErrorAction SilentlyContinue } catch {}
    $bcModToolsSrc = @"
using System;
using System.Collections.Generic;
using System.Numerics;
using System.Security.Cryptography;
using System.Text;

public sealed class BcPeInspection {
    public bool IsValidPe;
    public ushort Machine;
    public bool IsX64;
    public bool IsPe32Plus;
    public uint EntryPointRva;
    public bool HasImports;
    public bool HasTls;
    public bool HasWxSection;
    public string[] Exports = new string[0];
    public bool HasViperLink;
    public bool HasViperInputHook;
    public bool HasViperHomeDir;
    public bool HasZroxLink;
    public bool HasZroxInputHook;
    public bool HasEmbeddedViperMagic;
    public string Error = "";
}

public static class BcModTools {
    // RFC 8032 Ed25519 constants
    private static readonly BigInteger P = (BigInteger.One << 255) - 19;
    private static readonly BigInteger L = (BigInteger.One << 252) + BigInteger.Parse("27742317777372353535851937790883648493");
    private static readonly BigInteger D = ModP(BigInteger.Multiply(new BigInteger(-121665), ModInv(new BigInteger(121666), P)));
    private static readonly BigInteger SqrtM1 = BigInteger.ModPow(new BigInteger(2), (P - 1) / 4, P);
    private static readonly BigInteger By = ModP(BigInteger.Multiply(new BigInteger(4), ModInv(new BigInteger(5), P)));
    private static readonly BigInteger Bx = RecoverX(By, 0);

    private struct ExtPoint {
        public BigInteger X, Y, Z, T;
        public ExtPoint(BigInteger x, BigInteger y, BigInteger z, BigInteger t) { X = x; Y = y; Z = z; T = t; }
    }

    private static BigInteger ModP(BigInteger v) {
        BigInteger r = v % P;
        return r.Sign < 0 ? r + P : r;
    }

    private static BigInteger ModL(BigInteger v) {
        BigInteger r = v % L;
        return r.Sign < 0 ? r + L : r;
    }

    private static BigInteger ModInv(BigInteger a, BigInteger m) {
        return BigInteger.ModPow(ModP(a), m - 2, m);
    }

    private static BigInteger FromLittleEndianUnsigned(byte[] bytes, int offset, int length) {
        byte[] tmp = new byte[length + 1];
        Buffer.BlockCopy(bytes, offset, tmp, 0, length);
        tmp[length] = 0;
        return new BigInteger(tmp);
    }

    private static BigInteger RecoverX(BigInteger y, int sign) {
        if (y >= P) return new BigInteger(-1);
        BigInteger y2 = ModP(y * y);
        BigInteger u = ModP(y2 - 1);
        BigInteger v = ModP(D * y2 + 1);
        BigInteger v3 = ModP(v * v * v);
        BigInteger v7 = ModP(v3 * v3 * v);
        BigInteger x = ModP(u * v3 * BigInteger.ModPow(ModP(u * v7), (P - 5) / 8, P));
        BigInteger check = ModP(v * x * x);
        if (check != u) {
            if (check == ModP(-u)) {
                x = ModP(x * SqrtM1);
            } else {
                return new BigInteger(-1);
            }
        }
        if (x.IsZero && sign != 0) return new BigInteger(-1);
        if ((int)(x & 1) != sign) x = ModP(-x);
        return x;
    }

    private static bool DecodePoint(byte[] enc, out ExtPoint pt) {
        pt = new ExtPoint(BigInteger.Zero, BigInteger.One, BigInteger.One, BigInteger.Zero);
        if (enc == null || enc.Length != 32) return false;
        byte[] copy = new byte[32];
        Buffer.BlockCopy(enc, 0, copy, 0, 32);
        int sign = (copy[31] >> 7) & 1;
        copy[31] &= 0x7F;
        BigInteger y = FromLittleEndianUnsigned(copy, 0, 32);
        if (y >= P) return false;
        BigInteger x = RecoverX(y, sign);
        if (x.Sign < 0) return false;
        pt = new ExtPoint(x, y, BigInteger.One, ModP(x * y));
        return true;
    }

    private static ExtPoint PointAdd(ExtPoint p1, ExtPoint p2) {
        BigInteger a = ModP((p1.Y - p1.X) * (p2.Y - p2.X));
        BigInteger b = ModP((p1.Y + p1.X) * (p2.Y + p2.X));
        BigInteger c = ModP(2 * p1.T * p2.T * D);
        BigInteger d = ModP(2 * p1.Z * p2.Z);
        BigInteger e = ModP(b - a);
        BigInteger f = ModP(d - c);
        BigInteger g = ModP(d + c);
        BigInteger h = ModP(b + a);
        return new ExtPoint(ModP(e * f), ModP(g * h), ModP(f * g), ModP(e * h));
    }

    private static ExtPoint PointDouble(ExtPoint p1) {
        BigInteger a = ModP(p1.X * p1.X);
        BigInteger b = ModP(p1.Y * p1.Y);
        BigInteger c = ModP(2 * p1.Z * p1.Z);
        BigInteger h = ModP(a + b);
        BigInteger e = ModP(h - ModP((p1.X + p1.Y) * (p1.X + p1.Y)));
        BigInteger g = ModP(a - b);
        BigInteger f = ModP(c + g);
        return new ExtPoint(ModP(e * f), ModP(g * h), ModP(f * g), ModP(e * h));
    }

    private static ExtPoint ScalarMul(ExtPoint p, BigInteger s) {
        ExtPoint q = new ExtPoint(BigInteger.Zero, BigInteger.One, BigInteger.One, BigInteger.Zero);
        ExtPoint cur = p;
        BigInteger k = s;
        while (k.Sign > 0) {
            if (!k.IsEven) q = PointAdd(q, cur);
            cur = PointDouble(cur);
            k >>= 1;
        }
        return q;
    }

    private static bool PointEqual(ExtPoint p1, ExtPoint p2) {
        if (ModP(p1.X * p2.Z) != ModP(p2.X * p1.Z)) return false;
        if (ModP(p1.Y * p2.Z) != ModP(p2.Y * p1.Z)) return false;
        return true;
    }

    private static bool IsIdentity(ExtPoint p) {
        return ModP(p.X).IsZero && ModP(p.Y) == ModP(p.Z);
    }

    private static byte[] HexToBytes(string hex) {
        if (string.IsNullOrEmpty(hex)) return null;
        string s = hex.Trim();
        if ((s.Length & 1) != 0) return null;
        byte[] outBytes = new byte[s.Length / 2];
        for (int i = 0; i < outBytes.Length; i++) {
            int hi = HexVal(s[i * 2]);
            int lo = HexVal(s[i * 2 + 1]);
            if (hi < 0 || lo < 0) return null;
            outBytes[i] = (byte)((hi << 4) | lo);
        }
        return outBytes;
    }

    private static int HexVal(char c) {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        return -1;
    }

    public static bool VerifyEd25519(byte[] message, byte[] sig64, byte[] pub32) {
        if (message == null || sig64 == null || pub32 == null) return false;
        if (sig64.Length != 64 || pub32.Length != 32) return false;

        ExtPoint A;
        if (!DecodePoint(pub32, out A)) return false;
        // Strict: reject small-order public keys (8*A == identity)
        ExtPoint A8 = PointDouble(PointDouble(PointDouble(A)));
        if (IsIdentity(A8)) return false;

        byte[] rBytes = new byte[32];
        Buffer.BlockCopy(sig64, 0, rBytes, 0, 32);
        ExtPoint R;
        if (!DecodePoint(rBytes, out R)) return false;
        // Strict: reject small-order R (8*R == identity)
        ExtPoint R8 = PointDouble(PointDouble(PointDouble(R)));
        if (IsIdentity(R8)) return false;

        BigInteger S = FromLittleEndianUnsigned(sig64, 32, 32);
        if (S >= L) return false;

        byte[] digest;
        using (var sha = SHA512.Create()) {
            byte[] buf = new byte[64 + message.Length];
            Buffer.BlockCopy(rBytes, 0, buf, 0, 32);
            Buffer.BlockCopy(pub32, 0, buf, 32, 32);
            Buffer.BlockCopy(message, 0, buf, 64, message.Length);
            digest = sha.ComputeHash(buf);
        }
        BigInteger k = ModL(FromLittleEndianUnsigned(digest, 0, digest.Length));

        ExtPoint B = new ExtPoint(Bx, By, BigInteger.One, ModP(Bx * By));
        ExtPoint lhs = ScalarMul(B, S);
        ExtPoint rhs = PointAdd(R, ScalarMul(A, k));
        return PointEqual(lhs, rhs);
    }

    public static bool VerifySignedText(byte[] docBytes, string sigText, string[] pubKeyHexList) {
        if (docBytes == null || string.IsNullOrWhiteSpace(sigText) || pubKeyHexList == null || pubKeyHexList.Length == 0) {
            return false;
        }
        var keys = new List<byte[]>();
        foreach (string kh in pubKeyHexList) {
            byte[] kb = HexToBytes(kh);
            if (kb != null && kb.Length == 32) keys.Add(kb);
        }
        if (keys.Count == 0) return false;
        string[] lines = sigText.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries);
        foreach (string rawLine in lines) {
            byte[] sig = HexToBytes(rawLine);
            if (sig == null || sig.Length != 64) continue;
            foreach (byte[] pub in keys) {
                if (VerifyEd25519(docBytes, sig, pub)) return true;
            }
        }
        return false;
    }

    private static ushort ReadU16(byte[] d, int o) {
        return (ushort)(d[o] | (d[o + 1] << 8));
    }

    private static uint ReadU32(byte[] d, int o) {
        return (uint)(d[o] | (d[o + 1] << 8) | (d[o + 2] << 16) | (d[o + 3] << 24));
    }

    private static bool ContainsAscii(byte[] haystack, byte[] needle) {
        if (haystack == null || needle == null || needle.Length == 0 || haystack.Length < needle.Length) return false;
        byte first = needle[0];
        int limit = haystack.Length - needle.Length;
        for (int i = 0; i <= limit; i++) {
            if (haystack[i] != first) continue;
            bool match = true;
            for (int j = 1; j < needle.Length; j++) {
                if (haystack[i + j] != needle[j]) { match = false; break; }
            }
            if (match) return true;
        }
        return false;
    }

    public static BcPeInspection InspectPe(byte[] data) {
        var r = new BcPeInspection();
        if (data == null || data.Length < 0x40 || data[0] != (byte)'M' || data[1] != (byte)'Z') {
            r.Error = "Missing MZ header";
            return r;
        }
        r.HasEmbeddedViperMagic = ContainsAscii(data, Encoding.ASCII.GetBytes("VIPRLNK1"));
        uint peOffU = ReadU32(data, 0x3C);
        if (peOffU > (uint)data.Length || peOffU + 24 > (uint)data.Length) {
            r.Error = "PE header out of range";
            return r;
        }
        int peOff = (int)peOffU;
        if (data[peOff] != (byte)'P' || data[peOff + 1] != (byte)'E' || data[peOff + 2] != 0 || data[peOff + 3] != 0) {
            r.Error = "Missing PE signature";
            return r;
        }
        r.IsValidPe = true;
        r.Machine = ReadU16(data, peOff + 4);
        r.IsX64 = (r.Machine == 0x8664);
        ushort numSections = ReadU16(data, peOff + 6);
        ushort optSize = ReadU16(data, peOff + 20);
        int optOff = peOff + 24;
        if (optOff + 2 > data.Length) return r;
        ushort magic = ReadU16(data, optOff);
        r.IsPe32Plus = (magic == 0x20B);
        if (optOff + 20 <= data.Length) {
            r.EntryPointRva = ReadU32(data, optOff + 16);
        }
        int ddCountOff = r.IsPe32Plus ? (optOff + 108) : (optOff + 92);
        int ddOff = r.IsPe32Plus ? (optOff + 112) : (optOff + 96);
        uint numRva = 0;
        if (ddCountOff + 4 <= data.Length && ddCountOff + 4 <= optOff + optSize) {
            numRva = ReadU32(data, ddCountOff);
            if (numRva > 16) numRva = 16;
        }
        uint expRva = 0, expSize = 0, impRva = 0, impSize = 0, tlsRva = 0, tlsSize = 0;
        if (numRva > 0 && ddOff + 8 <= data.Length) { expRva = ReadU32(data, ddOff); expSize = ReadU32(data, ddOff + 4); }
        if (numRva > 1 && ddOff + 16 <= data.Length) { impRva = ReadU32(data, ddOff + 8); impSize = ReadU32(data, ddOff + 12); }
        if (numRva > 9 && ddOff + 80 <= data.Length) { tlsRva = ReadU32(data, ddOff + 72); tlsSize = ReadU32(data, ddOff + 76); }
        r.HasImports = (impRva != 0 || impSize != 0);
        r.HasTls = (tlsRva != 0 || tlsSize != 0);

        int secOff = optOff + optSize;
        var secs = new List<uint[]>();
        for (int i = 0; i < numSections; i++) {
            int s = secOff + i * 40;
            if (s + 40 > data.Length) break;
            uint vSize = ReadU32(data, s + 8);
            uint vAddr = ReadU32(data, s + 12);
            uint rawSize = ReadU32(data, s + 16);
            uint rawPtr = ReadU32(data, s + 20);
            uint chars = ReadU32(data, s + 36);
            if ((chars & 0x20000000u) != 0 && (chars & 0x80000000u) != 0) r.HasWxSection = true;
            secs.Add(new uint[] { vAddr, Math.Max(vSize, rawSize), rawPtr, rawSize });
        }

        Func<uint, int> rvaToOff = (uint rva) => {
            for (int i = 0; i < secs.Count; i++) {
                uint va = secs[i][0], span = secs[i][1], rp = secs[i][2];
                if (rva >= va && (ulong)rva < (ulong)va + (ulong)span) {
                    ulong off = (ulong)rp + (ulong)(rva - va);
                    if (off < (ulong)data.Length) return (int)off;
                }
            }
            return -1;
        };

        var expList = new List<string>();
        if (expRva != 0 && expSize != 0) {
            int eo = rvaToOff(expRva);
            if (eo >= 0 && eo + 40 <= data.Length) {
                uint numNames = ReadU32(data, eo + 24);
                if (numNames > 8192) numNames = 8192;
                uint namesRva = ReadU32(data, eo + 32);
                int namesOff = rvaToOff(namesRva);
                if (namesOff >= 0) {
                    for (uint i = 0; i < numNames; i++) {
                        int entryOff = namesOff + (int)(i * 4);
                        if (entryOff + 4 > data.Length) break;
                        int noff = rvaToOff(ReadU32(data, entryOff));
                        if (noff < 0 || noff >= data.Length) continue;
                        int end = noff;
                        int maxEnd = Math.Min(data.Length, noff + 256);
                        while (end < maxEnd && data[end] != 0) end++;
                        string name = Encoding.ASCII.GetString(data, noff, end - noff);
                        expList.Add(name);
                        if (name == "VIPER_LINK") r.HasViperLink = true;
                        else if (name == "viper_input_hook") r.HasViperInputHook = true;
                        else if (name == "VIPER_HOME_DIR") r.HasViperHomeDir = true;
                        else if (name == "ZROX_LINK") r.HasZroxLink = true;
                        else if (name == "zrox_input_hook") r.HasZroxInputHook = true;
                    }
                }
            }
        }
        r.Exports = expList.ToArray();
        return r;
    }
}
"@
    Add-Type -TypeDefinition $bcModToolsSrc -ReferencedAssemblies @("System.Numerics") -ErrorAction Stop
}

function Get-ViperKeyConfig([string]$BinDir) {
    $fallback = [PSCustomObject]@{
        schema                 = 1
        frameworkRepo          = "viper-community/viper"
        managerRepo            = "viper-community/viper-mod-manager"
        viseRepo               = "letilav0/VISE"
        mirrorBaseUrl          = "https://viper-mods.com"
        requiredAbi            = 2
        minNativeCompatVersion = "0.3.13"
        releaseKeys            = @("bfd1880c40a3d1a9fe84c8558e098c4aacc4ffba27642c95e83f78553a944f55")
        storeKeys              = @(
            "84a9596f11b23cd23812bab8497795dfac58bbaeb941bb2b1336580dcc568a08",
            "bfd1880c40a3d1a9fe84c8558e098c4aacc4ffba27642c95e83f78553a944f55"
        )
    }
    if ([string]::IsNullOrWhiteSpace($BinDir)) { return $fallback }
    $p = Join-Path $BinDir "viper-keys.json"
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $fallback }
    try {
        $parsed = (Get-Content -LiteralPath $p -Raw -ErrorAction Stop) | ConvertFrom-Json
        if ($parsed.frameworkRepo) { $fallback.frameworkRepo = [string]$parsed.frameworkRepo }
        if ($parsed.managerRepo) { $fallback.managerRepo = [string]$parsed.managerRepo }
        if ($parsed.viseRepo) { $fallback.viseRepo = [string]$parsed.viseRepo }
        if ($parsed.mirrorBaseUrl) { $fallback.mirrorBaseUrl = [string]$parsed.mirrorBaseUrl }
        if ($parsed.requiredAbi) { $fallback.requiredAbi = [int]$parsed.requiredAbi }
        if ($parsed.minNativeCompatVersion) { $fallback.minNativeCompatVersion = [string]$parsed.minNativeCompatVersion }
        if ($parsed.releaseKeys -and @($parsed.releaseKeys).Count -gt 0) { $fallback.releaseKeys = @($parsed.releaseKeys | ForEach-Object { [string]$_ }) }
        if ($parsed.storeKeys -and @($parsed.storeKeys).Count -gt 0) { $fallback.storeKeys = @($parsed.storeKeys | ForEach-Object { [string]$_ }) }
    } catch {}
    return $fallback
}

function Compare-BcSemVer([string]$A, [string]$B) {
    $parse = {
        param([string]$v)
        $clean = ([string]$v).Trim().TrimStart('v', 'V')
        $pre = ""
        $dash = $clean.IndexOf('-')
        if ($dash -ge 0) {
            $pre = $clean.Substring($dash + 1)
            $clean = $clean.Substring(0, $dash)
        }
        $parts = @($clean -split '\.')
        $maj = if ($parts.Count -ge 1 -and $parts[0] -match '^\d+$') { [int]$parts[0] } else { 0 }
        $min = if ($parts.Count -ge 2 -and $parts[1] -match '^\d+$') { [int]$parts[1] } else { 0 }
        $pat = if ($parts.Count -ge 3 -and $parts[2] -match '^\d+$') { [int]$parts[2] } else { 0 }
        return [PSCustomObject]@{ Maj = $maj; Min = $min; Pat = $pat; Pre = $pre }
    }
    $pa = & $parse $A
    $pb = & $parse $B
    if ($pa.Maj -ne $pb.Maj) { return [Math]::Sign($pa.Maj - $pb.Maj) }
    if ($pa.Min -ne $pb.Min) { return [Math]::Sign($pa.Min - $pb.Min) }
    if ($pa.Pat -ne $pb.Pat) { return [Math]::Sign($pa.Pat - $pb.Pat) }
    if ([string]::IsNullOrEmpty($pa.Pre) -and -not [string]::IsNullOrEmpty($pb.Pre)) { return 1 }
    if (-not [string]::IsNullOrEmpty($pa.Pre) -and [string]::IsNullOrEmpty($pb.Pre)) { return -1 }
    return [string]::Compare($pa.Pre, $pb.Pre, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-BcSemVerAtLeast([string]$Actual, [string]$MinRequired) {
    if ([string]::IsNullOrWhiteSpace($Actual)) { return $false }
    return ((Compare-BcSemVer $Actual $MinRequired) -ge 0)
}

function Get-ViperPaths([string]$RootDir) {
    $viperHome = Join-Path $RootDir "viper"
    $nativeMods = Join-Path $RootDir "mods"
    return [PSCustomObject]@{
        RootDir           = $RootDir
        ViperHome         = $viperHome
        CoreDir           = (Join-Path $viperHome "core")
        CoreDll           = (Join-Path $viperHome "core\viper_core.dll")
        CoreAsiDll        = (Join-Path $viperHome "core\viper_asi.dll")
        ViperModsDir      = (Join-Path $viperHome "mods")
        ViperDisabledDir  = (Join-Path $viperHome "mods\.disabled")
        ViperStoreState   = (Join-Path $viperHome "mods\.store.toml")
        ViseDir           = (Join-Path $viperHome "vise")
        ViseCoreDll       = (Join-Path $viperHome "vise\vise_core.dll")
        ViseBootMarker    = (Join-Path $viperHome "vise\.viper-boot")
        ManagerDir        = (Join-Path $viperHome "manager")
        ManagerExe        = (Join-Path $viperHome "manager\viper-mod-manager.exe")
        ManagerStateFile  = (Join-Path $viperHome "manager\.viper-update-state.toml")
        ManagerPtrFile    = (Join-Path $viperHome "mod-manager.txt")
        LogsDir           = (Join-Path $viperHome "logs")
        CoreLogFile       = (Join-Path $viperHome "logs\viper-core.log")
        AsiLogFile        = (Join-Path $viperHome "logs\viper-asi.log")
        StatusDir         = (Join-Path $viperHome "status")
        ViperToml         = (Join-Path $viperHome "viper.toml")
        OverlayHotkeyFile = (Join-Path $viperHome "overlay_hotkey.txt")
        StateFile         = (Join-Path $viperHome ".bc-viper-state.json")
        NativeModsDir     = $nativeMods
        NativeDisabledDir = (Join-Path $nativeMods "disabled")
        NativeLoadOrder   = (Join-Path $nativeMods "load-order.txt")
        StagedAsiDll      = (Join-Path $nativeMods "viper_asi.dll")
        StoreCacheDir     = (Join-Path $RootDir "cache\viper-store")
        DownloadsDir      = (Join-Path $RootDir "cache\downloads")
    }
}

function Write-BcModFileAtomic([string]$Path, [string]$Content) {
    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $tmp = $Path + ".tmp." + $PID + "." + ([Guid]::NewGuid().ToString("N").Substring(0, 6))
    [System.IO.File]::WriteAllText($tmp, $Content, $utf8NoBom)
    for ($i = 0; $i -lt 15; $i++) {
        try {
            Move-Item -LiteralPath $tmp -Destination $Path -Force -ErrorAction Stop
            return
        } catch {
            if ($i -lt 14) { Start-Sleep -Milliseconds 25; continue }
            if (Test-Path -LiteralPath $tmp -PathType Leaf) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
            throw
        }
    }
}

function Test-BcUnsafeFileName([string]$Name) {
    if ([string]::IsNullOrWhiteSpace($Name)) { return $true }
    if ($Name.EndsWith(".") -or $Name.EndsWith(" ")) { return $true }
    if ($Name.IndexOfAny([char[]]@('/', '\', ':', '*', '?', '"', '<', '>', '|')) -ge 0) { return $true }
    $stem = ($Name -split '\.')[0].TrimEnd(' ').ToUpperInvariant()
    if ($stem -in @("CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$")) { return $true }
    if ($stem -match '^(COM|LPT)[0-9]$') { return $true }
    return $false
}

function Test-BcIsSymlinkOrJunction([string]$PathToCheck) {
    if (-not (Test-Path -LiteralPath $PathToCheck)) { return $false }
    try {
        $item = Get-Item -LiteralPath $PathToCheck -Force -ErrorAction Stop
        if ($item.LinkType -in @("SymbolicLink", "Junction")) { return $true }
    } catch {}
    return $false
}

function Get-BcSafeViperTomlContent {
    return @(
        "# ButterCream-safe default VIper settings (F7/F9/F10/F11 kept free for ButterCream)."
        "[viper]"
        "log_file = true"
        "model_wait_ms = 5000"
        "pad_menu = true"
        'pad_menu_chord = "View+Menu"'
        "pad_menu_hold_ms = 0"
        ""
        "[keys]"
        'menu = "F4, M"'
        'spawn_vehicle = "none"'
        'give_weapons = "none"'
        'clear_wanted = "none"'
        'never_wanted = "none"'
        'invincible = "none"'
        'spawn_companion = "none"'
        'spawn_prop = "none"'
        'inspect = "none"'
        'look = "none"'
        'teleport_waypoint = "none"'
        ""
        "[mod]"
        "ammo = 250"
        ""
    ) -join "`r`n"
}

function Test-BcIsStartSelectChord([string]$Chord) {
    if ([string]::IsNullOrWhiteSpace($Chord)) { return $false }
    $parts = @($Chord -split '\+' | ForEach-Object { ($_ -replace '[\s\-_]', '').ToLowerInvariant() } | Where-Object { $_ })
    if ($parts.Count -ne 2) { return $false }
    $sawView = $false
    $sawMenu = $false
    foreach ($p in $parts) {
        if ($p -in @("view", "back", "select", "share", "create")) { $sawView = $true }
        elseif ($p -in @("menu", "start", "options")) { $sawMenu = $true }
        else { return $false }
    }
    return ($sawView -and $sawMenu)
}

function Format-BcViperPadChord([string]$Chord) {
    if ([string]::IsNullOrWhiteSpace($Chord)) { return "Select + D-Pad Down (View+DPadDown)" }
    if (Test-BcIsStartSelectChord $Chord) { return "Start + Select (View+Menu)" }
    $pretty = @()
    foreach ($raw in ($Chord -split '\+')) {
        $t = $raw.Trim()
        if (-not $t) { continue }
        $norm = ($t -replace '[\s\-_]', '').ToLowerInvariant()
        switch ($norm) {
            "view" { $pretty += "Select/View" }
            "back" { $pretty += "Select/View" }
            "select" { $pretty += "Select/View" }
            "share" { $pretty += "Share/View" }
            "create" { $pretty += "Create/View" }
            "menu" { $pretty += "Start/Menu" }
            "start" { $pretty += "Start/Menu" }
            "options" { $pretty += "Options/Menu" }
            "dpaddown" { $pretty += "D-Pad Down" }
            "dpadup" { $pretty += "D-Pad Up" }
            "dpadleft" { $pretty += "D-Pad Left" }
            "dpadright" { $pretty += "D-Pad Right" }
            "lb" { $pretty += "LB/L1" }
            "l1" { $pretty += "LB/L1" }
            "rb" { $pretty += "RB/R1" }
            "r1" { $pretty += "RB/R1" }
            default { $pretty += $t }
        }
    }
    return ($pretty -join " + ")
}

function Add-BcDefaultPadChordToToml([string]$Content) {
    if ([string]::IsNullOrWhiteSpace($Content)) { return (Get-BcSafeViperTomlContent) }
    $lines = $Content -split "`r?`n", -1
    $section = ""
    $hasChord = $false
    $chordValue = ""
    $hasPadMenu = $false
    $padMenuOff = $false
    $hasHoldMs = $false
    $viperHeaderIdx = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        $trim = $lines[$i].Trim().TrimStart([char]0xFEFF)
        if (-not $trim -or $trim.StartsWith("#")) { continue }
        if ($trim -match '^\[([^\]]+)\]') {
            $section = $Matches[1].Trim().ToLowerInvariant()
            if ($section -eq "viper" -and $viperHeaderIdx -lt 0) { $viperHeaderIdx = $i }
            continue
        }
        if ($trim -match '^([A-Za-z0-9_.\-]+)\s*=\s*(.*)$') {
            $kRaw = $Matches[1].Trim().ToLowerInvariant()
            $isViperKey = $kRaw.StartsWith("viper.") -or ($section -in @("", "viper"))
            if (-not $isViperKey) { continue }
            $k = if ($kRaw.StartsWith("viper.")) { $kRaw.Substring(6) } else { $kRaw }
            $v = $Matches[2].Trim()
            if ($k -eq "pad_menu_chord") {
                $hasChord = $true
                $chordValue = Unwrap-BcConfigHotkeyValue $v
            }
            elseif ($k -eq "pad_menu") {
                $hasPadMenu = $true
                $valClean = ($v -replace '#.*$', '').Trim().Trim('"').Trim("'").ToLowerInvariant()
                if ($valClean -in @("0", "false", "no", "off")) { $padMenuOff = $true }
            }
            elseif ($k -eq "pad_menu_hold_ms") { $hasHoldMs = $true }
        }
    }
    # Never override a user's explicit pad_menu = false or custom non-Start+Select chord.
    if ($padMenuOff) { return $Content }
    $insert = New-Object System.Collections.Generic.List[string]
    if ($hasChord) {
        if (-not (Test-BcIsStartSelectChord $chordValue) -or $hasHoldMs) { return $Content }
        $insert.Add("pad_menu_hold_ms = 0")
    } else {
        if (-not $hasPadMenu) { $insert.Add("pad_menu = true") }
        $insert.Add('pad_menu_chord = "View+Menu"')
        if (-not $hasHoldMs) { $insert.Add("pad_menu_hold_ms = 0") }
    }
    if ($viperHeaderIdx -ge 0) {
        $out = New-Object System.Collections.Generic.List[string]
        for ($i = 0; $i -lt $lines.Count; $i++) {
            $out.Add($lines[$i])
            if ($i -eq $viperHeaderIdx) {
                foreach ($nl in $insert) { $out.Add($nl) }
            }
        }
        return ($out -join "`r`n")
    }
    $head = New-Object System.Collections.Generic.List[string]
    $head.Add("[viper]")
    foreach ($nl in $insert) { $head.Add($nl) }
    $head.Add("")
    foreach ($l in $lines) { $head.Add($l) }
    return ($head -join "`r`n")
}

function Set-BcViperPadChord([string]$RootDir, [string]$Chord = "View+Menu", [int]$HoldMs = 0) {
    Ensure-ViperSafeDefaults $RootDir
    $vp = Get-ViperPaths $RootDir
    $raw = if (Test-Path -LiteralPath $vp.ViperToml -PathType Leaf) { Get-Content -LiteralPath $vp.ViperToml -Raw -ErrorAction SilentlyContinue } else { "" }
    if ($null -eq $raw) { $raw = "" }
    $lines = $raw -split "`r?`n", -1
    $section = ""
    $viperHeaderIdx = -1
    $out = New-Object System.Collections.Generic.List[string]
    $sawMenu = $false; $sawChord = $false; $sawHold = $false
    foreach ($line in $lines) {
        $trim = $line.Trim().TrimStart([char]0xFEFF)
        if ($trim -match '^\[([^\]]+)\]') {
            if ($section -eq "viper") {
                if (-not $sawMenu) { $out.Add("pad_menu = true"); $sawMenu = $true }
                if (-not $sawChord) { $out.Add("pad_menu_chord = `"$Chord`""); $sawChord = $true }
                if (-not $sawHold) { $out.Add("pad_menu_hold_ms = $HoldMs"); $sawHold = $true }
            }
            $section = $Matches[1].Trim().ToLowerInvariant()
            if ($section -eq "viper" -and $viperHeaderIdx -lt 0) { $viperHeaderIdx = $out.Count }
            $out.Add($line)
            continue
        }
        if ($section -eq "viper" -and $trim -match '^([A-Za-z0-9_.\-]+)\s*=') {
            $k = $Matches[1].Trim().ToLowerInvariant()
            if ($k -eq "pad_menu") { $out.Add("pad_menu = true"); $sawMenu = $true; continue }
            if ($k -eq "pad_menu_chord") { $out.Add("pad_menu_chord = `"$Chord`""); $sawChord = $true; continue }
            if ($k -eq "pad_menu_hold_ms") { $out.Add("pad_menu_hold_ms = $HoldMs"); $sawHold = $true; continue }
        }
        $out.Add($line)
    }
    if ($section -eq "viper") {
        if (-not $sawMenu) { $out.Add("pad_menu = true"); $sawMenu = $true }
        if (-not $sawChord) { $out.Add("pad_menu_chord = `"$Chord`""); $sawChord = $true }
        if (-not $sawHold) { $out.Add("pad_menu_hold_ms = $HoldMs"); $sawHold = $true }
    }
    if ($viperHeaderIdx -lt 0) {
        $prep = New-Object System.Collections.Generic.List[string]
        $prep.Add("[viper]")
        $prep.Add("pad_menu = true")
        $prep.Add("pad_menu_chord = `"$Chord`"")
        $prep.Add("pad_menu_hold_ms = $HoldMs")
        $prep.Add("")
        foreach ($l in $out) { $prep.Add($l) }
        $out = $prep
    }
    Write-BcModFileAtomic -Path $vp.ViperToml -Content ($out -join "`r`n")
}

function Format-BcHotkeyActionLabel([string]$Action) {
    $words = ($Action -split '[_\-\.\s]+' | Where-Object { $_ })
    if ($words.Count -eq 0) { return $Action }
    $mapped = foreach ($w in $words) {
        if ($w.Length -eq 1) { $w.ToUpperInvariant() }
        else { $w.Substring(0, 1).ToUpperInvariant() + $w.Substring(1).ToLowerInvariant() }
    }
    return ($mapped -join " ")
}

function Unwrap-BcConfigHotkeyValue([string]$Raw) {
    $v = $Raw.Trim()
    for ($pass = 0; $pass -lt 4; $pass++) {
        if ($v.StartsWith('"') -and $v.Length -ge 2) {
            $end = $v.IndexOf('"', 1)
            if ($end -gt 0) { $v = $v.Substring(1, $end - 1).Trim(); continue }
        }
        if ($v.StartsWith("'") -and $v.Length -ge 2) {
            $end = $v.IndexOf("'", 1)
            if ($end -gt 0) { $v = $v.Substring(1, $end - 1).Trim(); continue }
        }
        $v = ($v -replace '\s*#.*$', '').Trim()
        break
    }
    return $v
}

function Parse-BcConfigHotkeys([string]$FilePath) {
    $res = [PSCustomObject]@{
        ViperPadMenu   = $null
        ViperPadChord  = ""
        ViperPadHoldMs = $null
        Bindings       = (New-Object System.Collections.Generic.List[object])
    }
    if ([string]::IsNullOrWhiteSpace($FilePath) -or -not (Test-Path -LiteralPath $FilePath -PathType Leaf)) { return $res }
    try {
        $fi = Get-Item -LiteralPath $FilePath -ErrorAction Stop
        if ($fi.Length -gt 262144) { return $res }
        $raw = Get-Content -LiteralPath $FilePath -Raw -ErrorAction Stop
    } catch { return $res }
    if ([string]::IsNullOrEmpty($raw)) { return $res }

    $keySections = @("keys", "hotkeys", "hotkey", "keybinds", "keybindings", "bindings", "controls", "shortcuts")
    $seen = @{}
    $section = ""
    foreach ($rawLine in ($raw -split "`r?`n")) {
        $line = $rawLine.Trim().TrimStart([char]0xFEFF)
        if (-not $line -or $line.StartsWith("#") -or $line.StartsWith(";")) { continue }
        if ($line -match '^\[([^\]]+)\]') {
            $section = $Matches[1].Trim().ToLowerInvariant()
            continue
        }
        if ($line -notmatch '^([A-Za-z0-9_.\-]+)\s*=\s*(.*)$') { continue }
        $k = $Matches[1].Trim()
        $kLow = $k.ToLowerInvariant()
        $val = Unwrap-BcConfigHotkeyValue $Matches[2]
        if ($val -match '^([A-Za-z0-9_+,\-\s]+?)\s*;\s*.*$' -and $kLow -notmatch 'chord') {
            $val = $Matches[1].Trim()
        }
        if ($section -in @("", "viper") -or $kLow.StartsWith("viper.")) {
            $vk = if ($kLow.StartsWith("viper.")) { $kLow.Substring(6) } else { $kLow }
            if ($vk -eq "pad_menu") {
                $vl = $val.ToLowerInvariant()
                if ($vl -in @("1", "true", "yes", "on")) { $res.ViperPadMenu = $true }
                elseif ($vl -in @("0", "false", "no", "off")) { $res.ViperPadMenu = $false }
                continue
            }
            if ($vk -eq "pad_menu_chord") { $res.ViperPadChord = $val; continue }
            if ($vk -eq "pad_menu_hold_ms") {
                $ms = 0
                if ([int]::TryParse($val, [ref]$ms) -and $ms -ge 0 -and $ms -le 5000) { $res.ViperPadHoldMs = $ms }
                continue
            }
        }
        $effSec = $section
        $effKey = $k
        if ($kLow -match '^([a-z0-9_]+)\.([a-z0-9_.\-]+)$' -and $Matches[1] -in $keySections) {
            $effSec = $Matches[1]
            $effKey = $Matches[2]
        }
        $isKeySec = ($effSec -in $keySections)
        $isModKey = (-not $isKeySec -and $effSec -in @("mod", "settings", "general", "ui", "overlay") -and $kLow -match '(^|_)(key|hotkey|hotkeys|bind|keybind|toggle_key|menu_key|open_key|shortcut)(_|$)')
        if (-not $isKeySec -and -not $isModKey) { continue }
        $isUnbound = ([string]::IsNullOrWhiteSpace($val) -or $val.Equals("none", [System.StringComparison]::OrdinalIgnoreCase) -or $val.Equals("unbound", [System.StringComparison]::OrdinalIgnoreCase) -or $val.Equals("off", [System.StringComparison]::OrdinalIgnoreCase))
        $dispKey = if ($isUnbound) { "Unbound" } else { $val }
        $dedup = $effKey.ToLowerInvariant()
        $entry = [PSCustomObject]@{
            Section   = if ($effSec) { $effSec } else { "keys" }
            Action    = $effKey
            Label     = (Format-BcHotkeyActionLabel $effKey)
            Keys      = $dispKey
            IsUnbound = $isUnbound
        }
        if ($seen.ContainsKey($dedup)) {
            $res.Bindings[$seen[$dedup]] = $entry
        } else {
            $seen[$dedup] = $res.Bindings.Count
            $res.Bindings.Add($entry)
        }
    }
    return $res
}

function Get-BcInstalledHotkeySummary([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $globalParsed = Parse-BcConfigHotkeys $vp.ViperToml
    $padMenu = if ($null -ne $globalParsed.ViperPadMenu) { [bool]$globalParsed.ViperPadMenu } else { $true }
    $padChord = if (-not [string]::IsNullOrWhiteSpace($globalParsed.ViperPadChord)) { $globalParsed.ViperPadChord } else { "View+DPadDown" }
    $padHold = if ($null -ne $globalParsed.ViperPadHoldMs) { [int]$globalParsed.ViperPadHoldMs } else { 600 }
    $overlayHk = "none"
    if (Test-Path -LiteralPath $vp.OverlayHotkeyFile -PathType Leaf) {
        try {
            $oh = (Get-Content -LiteralPath $vp.OverlayHotkeyFile -Raw -ErrorAction SilentlyContinue).Trim()
            if ($oh) { $overlayHk = $oh }
        } catch {}
    }

    $modsList = New-Object System.Collections.Generic.List[object]
    $vMods = @(Get-InstalledViperMods $RootDir)
    foreach ($vm in $vMods) {
        $isTrainer = $vm.FileName.Equals("viper_trainer.dll", [System.StringComparison]::OrdinalIgnoreCase)
        $cfgPath = $vm.ConfigPath
        $parsed = $null
        if ($cfgPath) { $parsed = Parse-BcConfigHotkeys $cfgPath }
        $binds = New-Object System.Collections.Generic.List[object]
        if ($parsed) {
            foreach ($b in $parsed.Bindings) { $binds.Add($b) }
        }
        if ($vm.IsFramework -and $binds.Count -eq 0) { continue }
        $note = ""
        if ($isTrainer) {
            $note = if ($padMenu -and (Test-BcIsStartSelectChord $padChord)) {
                "Also opens with Start + Select on controller (no Pause/Map leak behind menu)."
            } else {
                "Also opens with controller chord: $(Format-BcViperPadChord $padChord)."
            }
        } elseif ($binds.Count -eq 0) {
            if ($cfgPath) {
                $note = "No [keys] entries found in $(Split-Path -Leaf $cfgPath). Use controller chord or check the mod's README."
            } else {
                $note = "Uses built-in defaults (no per-mod .toml config file). Use Start + Select if it registers a VIper menu."
            }
        }
        $modsList.Add([PSCustomObject]@{
            DisplayName = $vm.DisplayName
            FileName    = $vm.FileName
            Role        = $vm.Role
            Enabled     = [bool]$vm.Enabled
            ConfigPath  = [string]$cfgPath
            Bindings    = @($binds.ToArray())
            Note        = $note
        })
    }

    # VISE mods (Luau scripts / VFS packs)
    if (Get-Command Get-InstalledViseMods -ErrorAction SilentlyContinue) {
        foreach ($vs in @(Get-InstalledViseMods $RootDir)) {
            $cfgCand = ""
            if ($vs.PSObject.Properties['Path'] -and $vs.Path -and (Test-Path -LiteralPath $vs.Path -PathType Leaf)) {
                $stem = [System.IO.Path]::GetFileNameWithoutExtension($vs.Path)
                $dir = Split-Path -Parent $vs.Path
                foreach ($ext in @(".toml", ".ini")) {
                    $p = Join-Path $dir ($stem + $ext)
                    if (Test-Path -LiteralPath $p -PathType Leaf) { $cfgCand = $p; break }
                }
            }
            $binds = @()
            if ($cfgCand) { $binds = @((Parse-BcConfigHotkeys $cfgCand).Bindings.ToArray()) }
            $modsList.Add([PSCustomObject]@{
                DisplayName = if ($vs.PSObject.Properties['DisplayName'] -and $vs.DisplayName) { [string]$vs.DisplayName } elseif ($vs.PSObject.Properties['Name'] -and $vs.Name) { [string]$vs.Name } else { [string]$vs.Id }
                FileName    = if ($vs.PSObject.Properties['FileName'] -and $vs.FileName) { [string]$vs.FileName } else { [string]$vs.Id }
                Role        = "VISE"
                Enabled     = if ($vs.PSObject.Properties['Enabled']) { [bool]$vs.Enabled } else { $true }
                ConfigPath  = $cfgCand
                Bindings    = $binds
                Note        = if ($binds.Count -eq 0) { "VISE script/pack - check the mod's own settings or scripts\ folder if it binds keys." } else { "" }
            })
        }
    }

    # Native mods (.\mods\*.dll / *.asi, excluding viper_asi.dll)
    $binDirGuess = Join-Path $RootDir "bin"
    if (Get-Command Get-InstalledNativeMods -ErrorAction SilentlyContinue) {
        foreach ($nm in @(Get-InstalledNativeMods -RootDir $RootDir -BinDir $binDirGuess)) {
            $nStem = [System.IO.Path]::GetFileNameWithoutExtension($nm.FileName)
            $nDir = Split-Path -Parent $nm.FullPath
            $cfgCand = ""
            foreach ($ext in @(".ini", ".toml")) {
                $p = Join-Path $nDir ($nStem + $ext)
                if (Test-Path -LiteralPath $p -PathType Leaf) { $cfgCand = $p; break }
            }
            $binds = @()
            if ($cfgCand) { $binds = @((Parse-BcConfigHotkeys $cfgCand).Bindings.ToArray()) }
            $modsList.Add([PSCustomObject]@{
                DisplayName = $nm.DisplayName
                FileName    = $nm.FileName
                Role        = "Native"
                Enabled     = [bool]$nm.Enabled
                ConfigPath  = $cfgCand
                Bindings    = $binds
                Note        = if ($binds.Count -eq 0) { "No hotkeys found in companion .ini/.toml file." } else { "" }
            })
        }
    }

    $sortedMods = @($modsList.ToArray() | Sort-Object @{ Expression = { if ($_.Enabled) { 0 } else { 1 } } }, @{ Expression = { if ($_.Role -eq "Trainer") { 0 } elseif ($_.Role -eq "VIper") { 1 } elseif ($_.Role -eq "VISE") { 2 } else { 3 } } }, DisplayName)
    $hasTrainer = @($sortedMods | Where-Object { $_.FileName.Equals("viper_trainer.dll", [System.StringComparison]::OrdinalIgnoreCase) }).Count -gt 0

    return [PSCustomObject]@{
        ViperTomlPath        = $vp.ViperToml
        ViperTomlExists      = (Test-Path -LiteralPath $vp.ViperToml -PathType Leaf)
        ViperPadMenu         = $padMenu
        ViperPadChord        = $padChord
        ViperPadChordDisplay = (Format-BcViperPadChord $padChord)
        ViperPadHoldMs       = $padHold
        IsStartSelectChord   = ($padMenu -and (Test-BcIsStartSelectChord $padChord))
        OverlayHotkey        = $overlayHk
        HasTrainer           = $hasTrainer
        GlobalBindings       = @($globalParsed.Bindings.ToArray())
        Mods                 = $sortedMods
    }
}

function Ensure-ViperSafeDefaults([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    New-Item -ItemType Directory -Path $vp.ViperHome, $vp.CoreDir, $vp.ViperModsDir, $vp.LogsDir, $vp.StatusDir -Force | Out-Null
    if (-not (Test-Path -LiteralPath $vp.ViperToml -PathType Leaf)) {
        Write-BcModFileAtomic -Path $vp.ViperToml -Content (Get-BcSafeViperTomlContent)
    } else {
        try {
            $curToml = Get-Content -LiteralPath $vp.ViperToml -Raw -ErrorAction Stop
            $updToml = Add-BcDefaultPadChordToToml $curToml
            if ($updToml -ne $curToml) {
                Write-BcModFileAtomic -Path $vp.ViperToml -Content $updToml
            }
        } catch {}
    }
    if (-not (Test-Path -LiteralPath $vp.OverlayHotkeyFile -PathType Leaf)) {
        Write-BcModFileAtomic -Path $vp.OverlayHotkeyFile -Content "none`r`n"
    }
}

$script:bcViperStateCache = @{}

function Read-ViperStateFile([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $def = [PSCustomObject]@{
        installed         = $false
        enabled           = $false
        version           = ""
        tag               = ""
        abi               = 0
        installedAtUtc    = ""
        allowTelemetry    = $false
        allowOverlayHost  = $false
        storeConsentSeen  = $false
        files             = @{}
    }
    if (-not (Test-Path -LiteralPath $vp.StateFile -PathType Leaf)) { return $def }
    $cacheKey = $vp.StateFile.ToLowerInvariant()
    $fiTicks = [int64]-1; $fiLen = [int64]-1
    try {
        $fi = New-Object System.IO.FileInfo($vp.StateFile)
        $fiTicks = $fi.LastWriteTimeUtc.Ticks; $fiLen = $fi.Length
        if ($script:bcViperStateCache.ContainsKey($cacheKey)) {
            $ce = $script:bcViperStateCache[$cacheKey]
            if ($ce.Ticks -eq $fiTicks -and $ce.Len -eq $fiLen) {
                return $ce.Data
            }
        }
    } catch {}
    try {
        $p = (Get-Content -LiteralPath $vp.StateFile -Raw -ErrorAction Stop) | ConvertFrom-Json
        if ($null -ne $p.installed) { $def.installed = [bool]$p.installed }
        if ($null -ne $p.enabled) { $def.enabled = [bool]$p.enabled }
        if ($p.version) { $def.version = [string]$p.version }
        if ($p.tag) { $def.tag = [string]$p.tag }
        if ($p.abi) { $def.abi = [int]$p.abi }
        if ($p.installedAtUtc) { $def.installedAtUtc = [string]$p.installedAtUtc }
        if ($null -ne $p.allowTelemetry) { $def.allowTelemetry = [bool]$p.allowTelemetry }
        if ($null -ne $p.allowOverlayHost) { $def.allowOverlayHost = [bool]$p.allowOverlayHost }
        if ($null -ne $p.storeConsentSeen) { $def.storeConsentSeen = [bool]$p.storeConsentSeen }
        if ($p.files) {
            $ht = @{}
            foreach ($prop in $p.files.PSObject.Properties) { $ht[$prop.Name] = [string]$prop.Value }
            $def.files = $ht
        }
        if ($fiTicks -ge 0) {
            $script:bcViperStateCache[$cacheKey] = [PSCustomObject]@{ Ticks = $fiTicks; Len = $fiLen; Data = $def }
        }
    } catch {}
    return $def
}

function Save-ViperStateFile([string]$RootDir, [object]$State) {
    $vp = Get-ViperPaths $RootDir
    New-Item -ItemType Directory -Path $vp.ViperHome -Force | Out-Null
    $json = $State | ConvertTo-Json -Depth 4
    Write-BcModFileAtomic -Path $vp.StateFile -Content $json
    if ($script:bcViperStateCache) {
        [void]$script:bcViperStateCache.Remove($vp.StateFile.ToLowerInvariant())
    }
}

function Invoke-BcHttpsStreamDownload {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$DestPath,
        [string]$DownloadsDir = "",
        [string]$ExpectedSha256 = "",
        [int64]$ExpectedSize = 0,
        [int64]$MaxBytes = 134217728,
        [scriptblock]$OnProgress = $null
    )
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $urlKey = ([System.BitConverter]::ToString($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Url))).Replace("-", "").ToLowerInvariant()).Substring(0, 16)
    } finally { $sha.Dispose() }

    if ([string]::IsNullOrWhiteSpace($DownloadsDir)) {
        $DownloadsDir = Split-Path -Parent $DestPath
    }
    if (-not (Test-Path -LiteralPath $DownloadsDir -PathType Container)) {
        New-Item -ItemType Directory -Path $DownloadsDir -Force | Out-Null
    }
    $partPath = Join-Path $DownloadsDir ("mod-" + $urlKey + ".part")
    if (Test-Path -LiteralPath $partPath -PathType Leaf) {
        Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
    }

    $currentUri = New-Object System.Uri($Url)
    $resp = $null
    try {
        for ($hop = 0; $hop -lt 6; $hop++) {
            if ($currentUri.Scheme -ne "https") {
                throw "Refusing non-HTTPS download URL: $($currentUri.AbsoluteUri)"
            }
            $req = [System.Net.HttpWebRequest]::Create($currentUri)
            $req.Method = "GET"
            $req.UserAgent = "ButterCream-Launcher/2.19"
            $req.AllowAutoRedirect = $false
            $req.Timeout = 20000
            $req.ReadWriteTimeout = 45000
            try {
                $resp = $req.GetResponse()
            } catch [System.Net.WebException] {
                if ($_.Exception.Response) { $resp = $_.Exception.Response } else { throw }
            }
            $code = [int]$resp.StatusCode
            if ($code -in @(301, 302, 303, 307, 308)) {
                $loc = $resp.Headers["Location"]
                $resp.Close()
                $resp = $null
                if ([string]::IsNullOrWhiteSpace($loc)) { throw "HTTP $code redirect missing Location header." }
                $currentUri = New-Object System.Uri($currentUri, $loc)
                continue
            }
            if ($code -ne 200) {
                $resp.Close()
                $resp = $null
                throw "HTTP $code downloading $Url"
            }
            break
        }
        if ($null -eq $resp) { throw "Too many HTTPS redirects (>6) for $Url" }

        [int64]$total = if ($resp.ContentLength -gt 0) { [int64]$resp.ContentLength } elseif ($ExpectedSize -gt 0) { $ExpectedSize } else { -1 }
        if ($total -gt $MaxBytes) {
            throw "Remote file size ($total bytes) exceeds safety limit ($MaxBytes bytes)."
        }

        $inStream = $resp.GetResponseStream()
        $outStream = New-Object System.IO.FileStream($partPath, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None)
        $hasher = [System.Security.Cryptography.SHA256]::Create()
        [int64]$received = 0
        try {
            $buf = New-Object byte[] 65536
            $lastTick = [Environment]::TickCount
            while ($true) {
                $n = $inStream.Read($buf, 0, $buf.Length)
                if ($n -le 0) { break }
                $received += $n
                if ($received -gt $MaxBytes) {
                    throw "Download exceeded maximum allowed size ($MaxBytes bytes)."
                }
                $outStream.Write($buf, 0, $n)
                [void]$hasher.TransformBlock($buf, 0, $n, $null, 0)
                if ($OnProgress) {
                    $now = [Environment]::TickCount
                    if (($now - $lastTick) -ge 150) {
                        $lastTick = $now
                        & $OnProgress $received $total
                    }
                }
            }
            $outStream.Flush()
            [void]$hasher.TransformFinalBlock((New-Object byte[] 0), 0, 0)
            $actualSha = [System.BitConverter]::ToString($hasher.Hash).Replace("-", "").ToLowerInvariant()
        } finally {
            $hasher.Dispose()
            $outStream.Dispose()
            $inStream.Dispose()
        }

        if ($ExpectedSize -gt 0 -and $received -ne $ExpectedSize) {
            throw "Size mismatch for $Url (expected $ExpectedSize bytes, got $received bytes)."
        }
        if (-not [string]::IsNullOrWhiteSpace($ExpectedSha256)) {
            $want = $ExpectedSha256.Trim().ToLowerInvariant()
            if ($actualSha -ne $want) {
                throw "SHA-256 mismatch for $Url (expected $want, got $actualSha)."
            }
        }
        $destParent = Split-Path -Parent $DestPath
        if ($destParent -and -not (Test-Path -LiteralPath $destParent -PathType Container)) {
            New-Item -ItemType Directory -Path $destParent -Force | Out-Null
        }
        if (Test-Path -LiteralPath $DestPath -PathType Leaf) {
            Remove-Item -LiteralPath $DestPath -Force
        }
        Move-Item -LiteralPath $partPath -Destination $DestPath -Force
        if ($OnProgress) { & $OnProgress $received $received }
        return [PSCustomObject]@{ Path = $DestPath; Bytes = $received; Sha256 = $actualSha }
    } catch {
        if (Test-Path -LiteralPath $partPath -PathType Leaf) {
            Remove-Item -LiteralPath $partPath -Force -ErrorAction SilentlyContinue
        }
        throw
    } finally {
        if ($resp) { $resp.Close() }
    }
}

function Invoke-BcHttpsGetBytes([string]$Url, [int64]$MaxBytes = 4194304) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $currentUri = New-Object System.Uri($Url)
    $resp = $null
    try {
        for ($hop = 0; $hop -lt 6; $hop++) {
            if ($currentUri.Scheme -ne "https") { throw "Refusing non-HTTPS URL: $($currentUri.AbsoluteUri)" }
            $req = [System.Net.HttpWebRequest]::Create($currentUri)
            $req.Method = "GET"
            $req.UserAgent = "ButterCream-Launcher/2.19"
            $req.AllowAutoRedirect = $false
            $req.Timeout = 15000
            $req.ReadWriteTimeout = 30000
            try { $resp = $req.GetResponse() } catch [System.Net.WebException] {
                if ($_.Exception.Response) { $resp = $_.Exception.Response } else { throw }
            }
            $code = [int]$resp.StatusCode
            if ($code -in @(301, 302, 303, 307, 308)) {
                $loc = $resp.Headers["Location"]
                $resp.Close(); $resp = $null
                if ([string]::IsNullOrWhiteSpace($loc)) { throw "HTTP $code redirect missing Location header." }
                $currentUri = New-Object System.Uri($currentUri, $loc)
                continue
            }
            if ($code -ne 200) {
                $resp.Close(); $resp = $null
                throw "HTTP $code fetching $Url"
            }
            break
        }
        if ($null -eq $resp) { throw "Too many redirects for $Url" }
        $inStream = $resp.GetResponseStream()
        $ms = New-Object System.IO.MemoryStream
        try {
            $buf = New-Object byte[] 32768
            while ($true) {
                $n = $inStream.Read($buf, 0, $buf.Length)
                if ($n -le 0) { break }
                if (($ms.Length + $n) -gt $MaxBytes) { throw "Response exceeded limit ($MaxBytes bytes) from $Url" }
                $ms.Write($buf, 0, $n)
            }
            return ,$ms.ToArray()
        } finally {
            $ms.Dispose()
            $inStream.Dispose()
        }
    } finally {
        if ($resp) { $resp.Close() }
    }
}

function Test-ViperSignedDoc {
    param(
        [Parameter(Mandatory = $true)][byte[]]$DocBytes,
        [Parameter(Mandatory = $true)][string]$SigText,
        [Parameter(Mandatory = $true)][string[]]$PublicKeys
    )
    if ($null -eq $DocBytes -or $DocBytes.Length -eq 0) {
        return [PSCustomObject]@{ Valid = $false; Error = "Empty signed document." }
    }
    if ([string]::IsNullOrWhiteSpace($SigText)) {
        return [PSCustomObject]@{ Valid = $false; Error = "Signature file is empty." }
    }
    Ensure-BcModTools
    $ok = [BcModTools]::VerifySignedText($DocBytes, $SigText, $PublicKeys)
    return [PSCustomObject]@{
        Valid = [bool]$ok
        Error = if ($ok) { "" } else { "Ed25519 signature verification failed (not signed by a pinned VIper key or file was altered)." }
    }
}

function Parse-ViperTomlValue([string]$Raw) {
    $s = $Raw.Trim()
    if ($s.Length -ge 2 -and $s.StartsWith('"') -and $s.EndsWith('"')) {
        $inner = $s.Substring(1, $s.Length - 2)
        $sb = New-Object System.Text.StringBuilder
        for ($i = 0; $i -lt $inner.Length; $i++) {
            $ch = $inner[$i]
            if ($ch -eq '\' -and ($i + 1) -lt $inner.Length) {
                $i++
                $nx = $inner[$i]
                switch ($nx) {
                    '"'  { [void]$sb.Append('"') }
                    '\'  { [void]$sb.Append('\') }
                    'n'  { [void]$sb.Append("`n") }
                    'r'  { [void]$sb.Append("`r") }
                    't'  { [void]$sb.Append("`t") }
                    'u'  {
                        if (($i + 4) -lt $inner.Length) {
                            $hex = $inner.Substring($i + 1, 4)
                            if ($hex -match '^[0-9a-fA-F]{4}$') {
                                [void]$sb.Append([char][Convert]::ToInt32($hex, 16))
                                $i += 4
                            } else { [void]$sb.Append('\u') }
                        }
                    }
                    default { [void]$sb.Append($nx) }
                }
            } else {
                [void]$sb.Append($ch)
            }
        }
        return $sb.ToString()
    }
    if ($s -eq "true") { return $true }
    if ($s -eq "false") { return $false }
    if ($s -match '^-?\d+$') { return [int64]$s }
    if ($s.StartsWith('[') -and $s.EndsWith(']')) {
        $arr = New-Object System.Collections.Generic.List[string]
        foreach ($m in [regex]::Matches($s, '"((?:\\.|[^"\\])*)"')) {
            $arr.Add((Parse-ViperTomlValue ('"' + $m.Groups[1].Value + '"')))
        }
        return ,$arr.ToArray()
    }
    return $s
}

function Parse-ViperStoreToml([string]$TomlText) {
    $index = [PSCustomObject]@{
        kind     = ""
        format   = 0
        expires  = [int64]0
        serial   = [int64]0
        mods     = New-Object System.Collections.Generic.List[object]
        revoked  = New-Object System.Collections.Generic.List[object]
        replaced = New-Object System.Collections.Generic.List[object]
    }
    $curKind = "root"
    $curObj = $null
    $subSection = ""
    foreach ($rawLn in ($TomlText -split "`r?`n")) {
        $ln = $rawLn.Trim()
        if ([string]::IsNullOrWhiteSpace($ln) -or $ln.StartsWith("#")) { continue }
        if ($ln -match '^\[\[([A-Za-z0-9_.-]+)\]\]$') {
            $sec = $Matches[1].ToLowerInvariant()
            $subSection = ""
            if ($sec -eq "mod" -or $sec -eq "vise_mod") {
                $curKind = "mod"
                $curObj = [PSCustomObject]@{
                    id          = ""
                    name        = ""
                    version     = ""
                    author      = ""
                    description = ""
                    file        = ""
                    url         = ""
                    sha256      = ""
                    size        = [int64]0
                    abi         = 0
                    framework   = if ($sec -eq "vise_mod") { "vise" } else { "viper" }
                    source      = ""
                    license     = ""
                    beta        = $null
                }
                $index.mods.Add($curObj)
            } elseif ($sec -eq "revoked") {
                $curKind = "revoked"
                $curObj = [PSCustomObject]@{ sha256 = ""; reason = "" }
                $index.revoked.Add($curObj)
            } elseif ($sec -eq "replaced") {
                $curKind = "replaced"
                $curObj = [PSCustomObject]@{ id = ""; name = ""; file = ""; replaced_by = ""; reason = ""; sha256s = @(); keys = @{} }
                $index.replaced.Add($curObj)
            } else {
                $curKind = "other"
                $curObj = $null
            }
            continue
        }
        if ($ln -match '^\[([A-Za-z0-9_.-]+)\]$') {
            $subSection = $Matches[1].ToLowerInvariant()
            if (($subSection -eq "mod.beta" -or $subSection -eq "vise_mod.beta") -and $curKind -eq "mod" -and $curObj) {
                $curObj.beta = [PSCustomObject]@{ version = ""; url = ""; sha256 = ""; size = [int64]0; abi = 0 }
            }
            continue
        }
        $eqIdx = $ln.IndexOf('=')
        if ($eqIdx -le 0) { continue }
        $k = $ln.Substring(0, $eqIdx).Trim()
        $rhs = $ln.Substring($eqIdx + 1).Trim()
        # Strip trailing unquoted comment
        if (-not $rhs.StartsWith('"') -and -not $rhs.StartsWith('[')) {
            $ci = $rhs.IndexOf('#')
            if ($ci -ge 0) { $rhs = $rhs.Substring(0, $ci).Trim() }
        }
        $val = Parse-ViperTomlValue $rhs
        if ($curKind -eq "root") {
            switch ($k) {
                "kind"    { $index.kind = [string]$val }
                "format"  { $index.format = [int]$val }
                "expires" { $index.expires = [int64]$val }
                "serial"  { $index.serial = [int64]$val }
            }
        } elseif ($curKind -eq "mod" -and $curObj) {
            if (($subSection -eq "mod.beta" -or $subSection -eq "vise_mod.beta") -and $curObj.beta) {
                switch ($k) {
                    "version" { $curObj.beta.version = [string]$val }
                    "url"     { $curObj.beta.url = [string]$val }
                    "sha256"  { $curObj.beta.sha256 = ([string]$val).ToLowerInvariant() }
                    "size"    { $curObj.beta.size = [int64]$val }
                    "abi"     { $curObj.beta.abi = [int]$val }
                }
            } else {
                switch ($k) {
                    "id"          { $curObj.id = [string]$val }
                    "name"        { $curObj.name = [string]$val }
                    "version"     { $curObj.version = [string]$val }
                    "author"      { $curObj.author = [string]$val }
                    "description" { $curObj.description = [string]$val }
                    "file"        { $curObj.file = [string]$val }
                    "url"         { $curObj.url = [string]$val }
                    "sha256"      { $curObj.sha256 = ([string]$val).ToLowerInvariant() }
                    "size"        { $curObj.size = [int64]$val }
                    "abi"         { $curObj.abi = [int]$val }
                    "framework"   { $curObj.framework = ([string]$val).ToLowerInvariant() }
                    "source"      { $curObj.source = [string]$val }
                    "license"     { $curObj.license = [string]$val }
                }
            }
        } elseif ($curKind -eq "revoked" -and $curObj) {
            switch ($k) {
                "sha256" { $curObj.sha256 = ([string]$val).ToLowerInvariant() }
                "reason" { $curObj.reason = [string]$val }
            }
        } elseif ($curKind -eq "replaced" -and $curObj) {
            if ($subSection -eq "replaced.keys") {
                $curObj.keys[$k] = [string]$val
            } else {
                switch ($k) {
                    "id"          { $curObj.id = [string]$val }
                    "name"        { $curObj.name = [string]$val }
                    "file"        { $curObj.file = [string]$val }
                    "replaced_by" { $curObj.replaced_by = [string]$val }
                    "reason"      { $curObj.reason = [string]$val }
                    "sha256s"     { $curObj.sha256s = @($val | ForEach-Object { ([string]$_).ToLowerInvariant() }) }
                }
            }
        }
    }
    return $index
}

function Test-ViperStoreIndex {
    param(
        [Parameter(Mandatory = $true)][byte[]]$DocBytes,
        [Parameter(Mandatory = $true)][string]$SigText,
        [Parameter(Mandatory = $true)][string[]]$StoreKeys,
        [int64]$MinSerial = 0,
        [int64]$NowUnix = 0
    )
    $sigCheck = Test-ViperSignedDoc -DocBytes $DocBytes -SigText $SigText -PublicKeys $StoreKeys
    if (-not $sigCheck.Valid) {
        return [PSCustomObject]@{ Valid = $false; Error = $sigCheck.Error; Index = $null }
    }
    $text = [System.Text.Encoding]::UTF8.GetString($DocBytes)
    $idx = Parse-ViperStoreToml $text
    if ($idx.kind -ne "viper-store") {
        return [PSCustomObject]@{ Valid = $false; Error = "Unexpected store kind '$($idx.kind)' (expected 'viper-store')."; Index = $null }
    }
    if ($idx.format -ne 1) {
        return [PSCustomObject]@{ Valid = $false; Error = "Unsupported store format '$($idx.format)' (expected 1)."; Index = $null }
    }
    if ($NowUnix -le 0) {
        $NowUnix = [int64][Math]::Floor(([DateTimeOffset]::UtcNow).ToUnixTimeSeconds())
    }
    if ($idx.expires -le 0 -or $NowUnix -gt $idx.expires) {
        return [PSCustomObject]@{ Valid = $false; Error = "Store index has expired (expires=$($idx.expires), now=$NowUnix)."; Index = $null }
    }
    if ($MinSerial -gt 0 -and $idx.serial -lt $MinSerial) {
        return [PSCustomObject]@{ Valid = $false; Error = "Store index rollback rejected (serial $($idx.serial) < seen $MinSerial)."; Index = $null }
    }
    return [PSCustomObject]@{ Valid = $true; Error = ""; Index = $idx }
}

function Get-LatestViperFrameworkManifest([string]$BinDir) {
    $cfg = Get-ViperKeyConfig $BinDir
    $url = "https://github.com/$($cfg.frameworkRepo)/releases/latest/download/framework-manifest.json"
    $bytes = Invoke-BcHttpsGetBytes -Url $url -MaxBytes 1048576
    $mf = ([System.Text.Encoding]::UTF8.GetString($bytes)) | ConvertFrom-Json
    if (-not $mf -or -not $mf.version -or -not $mf.tag -or -not $mf.files) {
        throw "Invalid framework-manifest.json returned from $url"
    }
    if ([int]$mf.abi -ne [int]$cfg.requiredAbi) {
        throw "VIper Framework ABI mismatch: remote is ABI $($mf.abi), expected ABI $($cfg.requiredAbi)."
    }
    return [PSCustomObject]@{
        Version = [string]$mf.version
        Tag     = [string]$mf.tag
        Abi     = [int]$mf.abi
        Repo    = $cfg.frameworkRepo
        Files   = $mf.files
    }
}

function Install-ViperFramework {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BinDir,
        [bool]$IncludeTrainer = $true,
        [bool]$EnableImmediately = $true,
        [object]$ManifestOverride = $null,
        [scriptblock]$OnProgress = $null
    )
    $vp = Get-ViperPaths $RootDir
    $cfg = Get-ViperKeyConfig $BinDir
    if ($OnProgress) { & $OnProgress "Fetching VIper Framework manifest..." 5 }
    $mf = if ($ManifestOverride) { $ManifestOverride } else { Get-LatestViperFrameworkManifest $BinDir }
    Ensure-ViperSafeDefaults $RootDir
    New-Item -ItemType Directory -Path $vp.NativeModsDir, $vp.DownloadsDir -Force | Out-Null

    $baseUrl = "https://github.com/$($cfg.frameworkRepo)/releases/download/$($mf.Tag)"
    $plan = New-Object System.Collections.Generic.List[object]
    $plan.Add([PSCustomObject]@{ Name = "viper_core.dll"; Dest = $vp.CoreDll; Required = $true })
    $plan.Add([PSCustomObject]@{ Name = "viper_asi.dll"; Dest = $vp.CoreAsiDll; Required = $true })

    $hotDisabled = Join-Path $vp.ViperModsDir "viper_hotload.dll.disabled"
    if (-not (Test-Path -LiteralPath $hotDisabled -PathType Leaf)) {
        $plan.Add([PSCustomObject]@{ Name = "viper_hotload.dll"; Dest = (Join-Path $vp.ViperModsDir "viper_hotload.dll"); Required = $true })
    }
    if ($IncludeTrainer) {
        $trDisabled = Join-Path $vp.ViperModsDir "viper_trainer.dll.disabled"
        if (-not (Test-Path -LiteralPath $trDisabled -PathType Leaf)) {
            $plan.Add([PSCustomObject]@{ Name = "viper_trainer.dll"; Dest = (Join-Path $vp.ViperModsDir "viper_trainer.dll"); Required = $false })
        }
    }

    $installedHashes = @{}
    $stepIdx = 0
    $totalSteps = [Math]::Max(1, $plan.Count)
    foreach ($item in $plan) {
        $stepIdx++
        $pctBase = [int](10 + (($stepIdx - 1) * 80 / $totalSteps))
        $meta = $mf.Files.PSObject.Properties[$item.Name]
        if (-not $meta -or -not $meta.Value -or -not $meta.Value.sha256) {
            if ($item.Required) { throw "framework-manifest.json is missing required file '$($item.Name)'." }
            continue
        }
        $wantSha = ([string]$meta.Value.sha256).ToLowerInvariant()
        $wantSz = [int64]$meta.Value.size
        if ($OnProgress) { & $OnProgress ("Downloading $($item.Name) ($stepIdx/$totalSteps)...") $pctBase }
        $dl = Invoke-BcHttpsStreamDownload `
            -Url ($baseUrl + "/" + $item.Name) `
            -DestPath $item.Dest `
            -DownloadsDir $vp.DownloadsDir `
            -ExpectedSha256 $wantSha `
            -ExpectedSize $wantSz `
            -MaxBytes 33554432
        $installedHashes[$item.Name] = $dl.Sha256
    }

    if ($OnProgress) { & $OnProgress "Finalizing portable VIper setup..." 94 }
    if ($EnableImmediately) {
        Copy-Item -LiteralPath $vp.CoreAsiDll -Destination $vp.StagedAsiDll -Force
    } elseif (Test-Path -LiteralPath $vp.StagedAsiDll -PathType Leaf) {
        Remove-Item -LiteralPath $vp.StagedAsiDll -Force -ErrorAction SilentlyContinue
    }

    $prev = Read-ViperStateFile $RootDir
    $state = [PSCustomObject]@{
        installed        = $true
        enabled          = [bool]$EnableImmediately
        version          = [string]$mf.Version
        tag              = [string]$mf.Tag
        abi              = [int]$mf.Abi
        installedAtUtc   = [DateTime]::UtcNow.ToString("o")
        allowTelemetry   = [bool]$prev.allowTelemetry
        allowOverlayHost = [bool]$prev.allowOverlayHost
        storeConsentSeen = [bool]$prev.storeConsentSeen
        files            = $installedHashes
    }
    Save-ViperStateFile -RootDir $RootDir -State $state
    if ($OnProgress) { & $OnProgress ("VIper Framework v$($mf.Version) ready.") 100 }
    return (Get-ViperFrameworkStatus -RootDir $RootDir -BinDir $BinDir)
}

function Set-ViperFrameworkEnabled([string]$RootDir, [string]$BinDir, [bool]$Enabled) {
    $vp = Get-ViperPaths $RootDir
    $state = Read-ViperStateFile $RootDir
    $corePresent = (Test-Path -LiteralPath $vp.CoreDll -PathType Leaf) -and (Test-Path -LiteralPath $vp.CoreAsiDll -PathType Leaf)
    if ($Enabled -and -not $corePresent) {
        throw "VIper Framework is not installed yet. Click 'Install VIper Framework' first."
    }
    if ($Enabled) {
        Ensure-ViperSafeDefaults $RootDir
        New-Item -ItemType Directory -Path $vp.NativeModsDir -Force | Out-Null
        Copy-Item -LiteralPath $vp.CoreAsiDll -Destination $vp.StagedAsiDll -Force
    } else {
        if (Test-Path -LiteralPath $vp.StagedAsiDll -PathType Leaf) {
            Remove-Item -LiteralPath $vp.StagedAsiDll -Force -ErrorAction SilentlyContinue
        }
    }
    $state.installed = $corePresent
    $state.enabled = [bool]$Enabled
    Save-ViperStateFile -RootDir $RootDir -State $state
    return (Get-ViperFrameworkStatus -RootDir $RootDir -BinDir $BinDir)
}

function Set-ViperTelemetryAllowed([string]$RootDir, [string]$BinDir, [bool]$Allow) {
    $vp = Get-ViperPaths $RootDir
    $state = Read-ViperStateFile $RootDir
    $state.allowTelemetry = [bool]$Allow
    Save-ViperStateFile -RootDir $RootDir -State $state
    if (Test-Path -LiteralPath $vp.ManagerStateFile -PathType Leaf) {
        [void](Ensure-ContainedViperManagerConfig -RootDir $RootDir -AllowTelemetry ([bool]$Allow) -SyncIfExists)
    }
    return (Get-ViperFrameworkStatus -RootDir $RootDir -BinDir $BinDir)
}

function Get-InstalledViperMods([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $vp.ViperModsDir -PathType Container)) { return @() }
    $storeMeta = @{}
    if (Test-Path -LiteralPath $vp.ViperStoreState -PathType Leaf) {
        try {
            $curId = ""
            foreach ($raw in (Get-Content -LiteralPath $vp.ViperStoreState -ErrorAction SilentlyContinue)) {
                $t = $raw.Trim()
                if ($t -match '^\[installed\.([^\]]+)\]$') {
                    $curId = $Matches[1].Trim().Trim('"')
                    $storeMeta[$curId] = [PSCustomObject]@{ Id = $curId; File = ""; Version = ""; Sha256 = "" }
                } elseif ($curId -and $t -match '^([A-Za-z0-9_]+)\s*=\s*"([^"]*)"$') {
                    $k = $Matches[1]; $v = $Matches[2]
                    if ($k -eq "file") { $storeMeta[$curId].File = $v }
                    elseif ($k -eq "version") { $storeMeta[$curId].Version = $v }
                    elseif ($k -eq "sha256") { $storeMeta[$curId].Sha256 = $v.ToLowerInvariant() }
                }
            }
        } catch {}
    }
    $byFile = @{}
    foreach ($sm in $storeMeta.Values) {
        if ($sm.File) { $byFile[$sm.File.ToLowerInvariant()] = $sm }
    }

    $items = @(Get-ChildItem -LiteralPath $vp.ViperModsDir -File -ErrorAction SilentlyContinue | Sort-Object Name)
    foreach ($fi in $items) {
        $n = $fi.Name
        $isEnabled = $false
        $baseName = ""
        if ($n.EndsWith(".dll", [System.StringComparison]::OrdinalIgnoreCase)) {
            $isEnabled = $true
            $baseName = $n
        } elseif ($n.EndsWith(".dll.disabled", [System.StringComparison]::OrdinalIgnoreCase)) {
            $isEnabled = $false
            $baseName = $n.Substring(0, $n.Length - ".disabled".Length)
        } else {
            continue
        }
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($baseName)
        $cfgPath = Join-Path $vp.ViperModsDir ($stem + ".toml")
        if (-not (Test-Path -LiteralPath $cfgPath -PathType Leaf) -and $baseName.Equals("viper_trainer.dll", [System.StringComparison]::OrdinalIgnoreCase)) {
            $cfgPath = $vp.ViperToml
        }
        $uiHtml = Join-Path $vp.ViperModsDir ($stem + ".ui.html")
        $sm = $byFile[$baseName.ToLowerInvariant()]
        $role = if ($baseName.Equals("viper_hotload.dll", [System.StringComparison]::OrdinalIgnoreCase)) {
            "Host"
        } elseif ($baseName.Equals("viper_trainer.dll", [System.StringComparison]::OrdinalIgnoreCase)) {
            "Trainer"
        } else {
            "VIper"
        }
        $displayName = if ($baseName.Equals("viper_hotload.dll", [System.StringComparison]::OrdinalIgnoreCase)) {
            "VIper Hot-Reload Host"
        } elseif ($baseName.Equals("viper_trainer.dll", [System.StringComparison]::OrdinalIgnoreCase)) {
            "VIper Trainer (Start+Select / F4)"
        } else {
            $stem
        }
        $out.Add([PSCustomObject]@{
            FileName     = $baseName
            ActualName   = $n
            FullPath     = $fi.FullName
            DisplayName  = $displayName
            Role         = $role
            Enabled      = $isEnabled
            SizeBytes    = [int64]$fi.Length
            StoreId      = if ($sm) { $sm.Id } else { "" }
            Version      = if ($sm) { $sm.Version } else { "" }
            ConfigPath   = if (Test-Path -LiteralPath $cfgPath -PathType Leaf) { $cfgPath } else { "" }
            HasUiHtml    = (Test-Path -LiteralPath $uiHtml -PathType Leaf)
            IsFramework  = ($role -eq "Host")
        })
    }
    return $out.ToArray()
}

function Set-ViperModEnabled([string]$RootDir, [string]$FileName, [bool]$Enabled) {
    $vp = Get-ViperPaths $RootDir
    if (Test-BcUnsafeFileName $FileName) { throw "Invalid mod filename: $FileName" }
    $onPath = Join-Path $vp.ViperModsDir $FileName
    $offPath = Join-Path $vp.ViperModsDir ($FileName + ".disabled")
    if ($Enabled) {
        if (Test-Path -LiteralPath $offPath -PathType Leaf) {
            if (Test-Path -LiteralPath $onPath -PathType Leaf) { Remove-Item -LiteralPath $onPath -Force }
            Move-Item -LiteralPath $offPath -Destination $onPath -Force
        }
    } else {
        if (Test-Path -LiteralPath $onPath -PathType Leaf) {
            if (Test-Path -LiteralPath $offPath -PathType Leaf) { Remove-Item -LiteralPath $offPath -Force }
            Move-Item -LiteralPath $onPath -Destination $offPath -Force
        }
    }
}

function Remove-ViperMod([string]$RootDir, [string]$FileName, [bool]$KeepConfig = $true) {
    $vp = Get-ViperPaths $RootDir
    if (Test-BcUnsafeFileName $FileName) { throw "Invalid mod filename: $FileName" }
    foreach ($p in @((Join-Path $vp.ViperModsDir $FileName), (Join-Path $vp.ViperModsDir ($FileName + ".disabled")))) {
        if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
    }
    if (-not $KeepConfig) {
        $stem = [System.IO.Path]::GetFileNameWithoutExtension($FileName)
        $cfg = Join-Path $vp.ViperModsDir ($stem + ".toml")
        if (Test-Path -LiteralPath $cfg -PathType Leaf) { Remove-Item -LiteralPath $cfg -Force }
    }
    if (Test-Path -LiteralPath $vp.ViperStoreState -PathType Leaf) {
        $stLocal = Read-ViperStoreLocalState $RootDir
        $dropIds = @($stLocal.installed.Keys | Where-Object { $stLocal.installed[$_].file -ieq $FileName })
        if ($dropIds.Count -gt 0) {
            foreach ($did in $dropIds) { $stLocal.installed.Remove($did) }
            Save-ViperStoreLocalState -RootDir $RootDir -State $stLocal
        }
    }
}

function Get-LegacyViperModsInfo([string]$RootDir) {
    $legacyDir = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "VIper\mods" } else { "" }
    $vp = Get-ViperPaths $RootDir
    if ([string]::IsNullOrWhiteSpace($legacyDir) -or -not (Test-Path -LiteralPath $legacyDir -PathType Container)) {
        return [PSCustomObject]@{ Available = $false; Path = ""; ModCount = 0; Files = @() }
    }
    if ($legacyDir.TrimEnd('\').Equals($vp.ViperModsDir.TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase)) {
        return [PSCustomObject]@{ Available = $false; Path = ""; ModCount = 0; Files = @() }
    }
    $skip = @("viper_hotload.dll", "viper_core.dll", "viper_asi.dll")
    $files = @(Get-ChildItem -LiteralPath $legacyDir -File -ErrorAction SilentlyContinue | Where-Object {
        ($_.Name.EndsWith(".dll", [System.StringComparison]::OrdinalIgnoreCase) -or $_.Name.EndsWith(".dll.disabled", [System.StringComparison]::OrdinalIgnoreCase)) -and
        ($skip -notcontains ($_.Name -replace '\.disabled$', '').ToLowerInvariant())
    })
    return [PSCustomObject]@{
        Available = ($files.Count -gt 0)
        Path      = $legacyDir
        ModCount  = $files.Count
        Files     = @($files | Select-Object -ExpandProperty Name)
    }
}

function Import-LegacyViperMods([string]$RootDir) {
    $info = Get-LegacyViperModsInfo $RootDir
    if (-not $info.Available) { return [PSCustomObject]@{ Copied = 0; Skipped = 0 } }
    $vp = Get-ViperPaths $RootDir
    Ensure-ViperSafeDefaults $RootDir
    $copied = 0; $skipped = 0
    foreach ($fn in $info.Files) {
        if (Test-BcUnsafeFileName $fn) { $skipped++; continue }
        $src = Join-Path $info.Path $fn
        $dst = Join-Path $vp.ViperModsDir $fn
        $alt = if ($fn.EndsWith(".disabled", [System.StringComparison]::OrdinalIgnoreCase)) {
            Join-Path $vp.ViperModsDir ($fn.Substring(0, $fn.Length - 9))
        } else {
            Join-Path $vp.ViperModsDir ($fn + ".disabled")
        }
        if ((Test-Path -LiteralPath $dst -PathType Leaf) -or (Test-Path -LiteralPath $alt -PathType Leaf)) {
            $skipped++
            continue
        }
        Copy-Item -LiteralPath $src -Destination $dst -Force
        $stem = [System.IO.Path]::GetFileNameWithoutExtension(($fn -replace '\.disabled$', ''))
        $srcToml = Join-Path $info.Path ($stem + ".toml")
        $dstToml = Join-Path $vp.ViperModsDir ($stem + ".toml")
        if ((Test-Path -LiteralPath $srcToml -PathType Leaf) -and -not (Test-Path -LiteralPath $dstToml -PathType Leaf)) {
            Copy-Item -LiteralPath $srcToml -Destination $dstToml -Force
        }
        $copied++
    }
    return [PSCustomObject]@{ Copied = $copied; Skipped = $skipped }
}

function Read-NativeLoadOrder([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $order = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $vp.NativeLoadOrder -PathType Leaf)) { return @() }
    if (Test-BcIsSymlinkOrJunction $vp.NativeLoadOrder) { return @() }
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($raw in (Get-Content -LiteralPath $vp.NativeLoadOrder -ErrorAction SilentlyContinue)) {
        $t = $raw.Trim().TrimStart([char]0xFEFF)
        if ([string]::IsNullOrWhiteSpace($t) -or $t.StartsWith("#")) { continue }
        if ($seen.Add($t)) { $order.Add($t) }
    }
    return $order.ToArray()
}

function Write-NativeLoadOrder([string]$RootDir, [string[]]$Order) {
    $vp = Get-ViperPaths $RootDir
    New-Item -ItemType Directory -Path $vp.NativeModsDir -Force | Out-Null
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# ButterCream native mods load order (one filename per line; managed by Launcher)")
    foreach ($n in @($Order)) {
        if (-not [string]::IsNullOrWhiteSpace($n)) { $lines.Add($n.Trim()) }
    }
    Write-BcModFileAtomic -Path $vp.NativeLoadOrder -Content (($lines -join "`r`n") + "`r`n")
}

function Get-InstalledNativeMods([string]$RootDir, [string]$BinDir) {
    $vp = Get-ViperPaths $RootDir
    $order = @(Read-NativeLoadOrder $RootDir)
    $list = New-Object System.Collections.Generic.List[object]

    $addDir = {
        param([string]$DirPath, [bool]$IsEnabled)
        if (-not (Test-Path -LiteralPath $DirPath -PathType Container)) { return }
        foreach ($fi in (Get-ChildItem -LiteralPath $DirPath -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
            $ext = $fi.Extension.ToLowerInvariant()
            if ($ext -notin @(".dll", ".asi")) { continue }
            if ($fi.Name.StartsWith("._")) { continue }
            if ($fi.Name.Equals("viper_asi.dll", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            $ordIdx = -1
            for ($oi = 0; $oi -lt $order.Count; $oi++) {
                if ($order[$oi].Equals($fi.Name, [System.StringComparison]::OrdinalIgnoreCase)) { $ordIdx = $oi; break }
            }
            $stem = [System.IO.Path]::GetFileNameWithoutExtension($fi.Name)
            $cfgPath = ""
            foreach ($cext in @(".ini", ".toml", ".json", ".cfg")) {
                $cand = Join-Path $DirPath ($stem + $cext)
                if (Test-Path -LiteralPath $cand -PathType Leaf) { $cfgPath = $cand; break }
            }
            $list.Add([PSCustomObject]@{
                FileName   = $fi.Name
                FullPath   = $fi.FullName
                Kind       = if ($ext -eq ".asi") { "ASI" } elseif ($fi.Name.Equals("ViceHook.dll", [System.StringComparison]::OrdinalIgnoreCase)) { "ASI Host" } else { "Native" }
                Enabled    = $IsEnabled
                SizeBytes  = [int64]$fi.Length
                OrderIndex = if ($ordIdx -ge 0) { $ordIdx } else { 999999 }
                ConfigPath = $cfgPath
                IsMfg      = $false
            })
        }
    }

    & $addDir $vp.NativeModsDir $true
    & $addDir $vp.NativeDisabledDir $false

    $sorted = @($list | Sort-Object @{ Expression = { -not $_.Enabled } }, OrderIndex, FileName)
    return $sorted
}

function Set-NativeModEnabled([string]$RootDir, [string]$FileName, [bool]$Enabled) {
    $vp = Get-ViperPaths $RootDir
    if (Test-BcUnsafeFileName $FileName) { throw "Invalid mod filename: $FileName" }
    New-Item -ItemType Directory -Path $vp.NativeModsDir, $vp.NativeDisabledDir -Force | Out-Null
    $onPath = Join-Path $vp.NativeModsDir $FileName
    $offPath = Join-Path $vp.NativeDisabledDir $FileName
    if ($Enabled) {
        if (Test-Path -LiteralPath $offPath -PathType Leaf) {
            if (Test-Path -LiteralPath $onPath -PathType Leaf) { Remove-Item -LiteralPath $onPath -Force }
            Move-Item -LiteralPath $offPath -Destination $onPath -Force
        }
    } else {
        if (Test-Path -LiteralPath $onPath -PathType Leaf) {
            if (Test-Path -LiteralPath $offPath -PathType Leaf) { Remove-Item -LiteralPath $offPath -Force }
            Move-Item -LiteralPath $onPath -Destination $offPath -Force
        }
    }
}

function Move-NativeModOrder([string]$RootDir, [string]$BinDir, [string]$FileName, [int]$Delta) {
    $mods = @(Get-InstalledNativeMods -RootDir $RootDir -BinDir $BinDir | Where-Object { $_.Enabled })
    $names = New-Object System.Collections.Generic.List[string]
    foreach ($m in $mods) { $names.Add($m.FileName) }
    $idx = -1
    for ($i = 0; $i -lt $names.Count; $i++) {
        if ($names[$i].Equals($FileName, [System.StringComparison]::OrdinalIgnoreCase)) { $idx = $i; break }
    }
    if ($idx -lt 0) { return }
    $newIdx = [Math]::Max(0, [Math]::Min($names.Count - 1, $idx + $Delta))
    if ($newIdx -eq $idx) { return }
    $item = $names[$idx]
    $names.RemoveAt($idx)
    $names.Insert($newIdx, $item)
    Write-NativeLoadOrder -RootDir $RootDir -Order $names.ToArray()
}

function Remove-NativeMod([string]$RootDir, [string]$FileName) {
    $vp = Get-ViperPaths $RootDir
    if (Test-BcUnsafeFileName $FileName) { throw "Invalid mod filename: $FileName" }
    foreach ($p in @((Join-Path $vp.NativeModsDir $FileName), (Join-Path $vp.NativeDisabledDir $FileName))) {
        if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
    }
    $order = @(Read-NativeLoadOrder $RootDir | Where-Object { -not $_.Equals($FileName, [System.StringComparison]::OrdinalIgnoreCase) })
    if (Test-Path -LiteralPath $vp.NativeLoadOrder -PathType Leaf) {
        Write-NativeLoadOrder -RootDir $RootDir -Order $order
    }
}

function Get-LegacyViperPadHostMods([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $found = New-Object System.Collections.Generic.List[string]
    if (-not (Test-Path -LiteralPath $vp.ViperModsDir -PathType Container)) { return @() }
    $enc = [System.Text.Encoding]::GetEncoding(28591)
    $dlls = @(Get-ChildItem -LiteralPath $vp.ViperModsDir -Filter "*.dll" -File -ErrorAction SilentlyContinue | Sort-Object { $_.Name.ToLowerInvariant() })
    foreach ($f in $dlls) {
        if ($f.Length -lt 16 -or $f.Length -gt 32MB) { continue }
        try {
            $text = [System.IO.File]::ReadAllText($f.FullName, $enc)
            $hasHomeDir = ($text.IndexOf("VIPER_HOME_DIR", [System.StringComparison]::Ordinal) -ge 0)
            $hasPadHost = ($text.IndexOf("pad_host", [System.StringComparison]::Ordinal) -ge 0) -or ($text.IndexOf("pad menu:", [System.StringComparison]::Ordinal) -ge 0)
            if (-not $hasHomeDir -and $hasPadHost) {
                $found.Add($f.Name)
            }
        } catch {}
    }
    return @($found.ToArray())
}

function Test-BcUpdateKeyDismissed([string[]]$IgnoredKeys, [string]$Key) {
    if (-not $IgnoredKeys -or [string]::IsNullOrWhiteSpace($Key)) { return $false }
    $norm = $Key.Trim().ToLowerInvariant()
    foreach ($k in $IgnoredKeys) {
        if ($k -and $k.Trim().ToLowerInvariant() -eq $norm) { return $true }
    }
    return $false
}

function Merge-BcDismissedUpdateKeys([string[]]$Existing, [string[]]$AddKeys) {
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $out = New-Object System.Collections.Generic.List[string]
    foreach ($src in @($Existing, $AddKeys)) {
        if (-not $src) { continue }
        foreach ($item in $src) {
            if ([string]::IsNullOrWhiteSpace($item)) { continue }
            $t = $item.Trim()
            if ($seen.Add($t)) { $out.Add($t) }
        }
    }
    return @($out.ToArray())
}

function Get-ViperModUpdateSummary {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BinDir,
        [object]$StoreIndex = $null,
        [object]$FrameworkManifest = $null
    )
    $st = Get-ViperFrameworkStatus -RootDir $RootDir -BinDir $BinDir
    $legacySet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($lf in @($st.LegacyPadHostMods)) { if ($lf) { [void]$legacySet.Add([string]$lf) } }

    $updates = New-Object System.Collections.Generic.List[object]
    $matchedLegacy = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    if ($FrameworkManifest -and $FrameworkManifest.Version -and $st.Installed -and $st.Version -and ((Compare-BcSemVer $FrameworkManifest.Version $st.Version) -gt 0)) {
        $updates.Add([PSCustomObject]@{
            Kind             = "framework"
            Id               = "viper-framework"
            Name             = "VIper Framework (Core + Trainer)"
            File             = "viper_core.dll"
            InstalledVersion = [string]$st.Version
            LatestVersion    = [string]$FrameworkManifest.Version
            Enabled          = [bool]$st.Enabled
            IsLegacyPadHost  = $false
            UpdateKey        = "viper-framework@$($FrameworkManifest.Version)"
            Entry            = $FrameworkManifest
        })
    }

    if ($StoreIndex -and $StoreIndex.mods -and $StoreIndex.mods.Count -gt 0) {
        $storeById = @{}
        $storeByFile = @{}
        foreach ($m in $StoreIndex.mods) {
            if ($m.id) { $storeById[$m.id.ToLowerInvariant()] = $m }
            if ($m.file) { $storeByFile[$m.file.ToLowerInvariant()] = $m }
        }
        $localViper = Read-ViperStoreLocalState $RootDir
        foreach ($vm in @(Get-InstalledViperMods $RootDir)) {
            if ($vm.IsFramework) { continue }
            $cand = $null
            if ($vm.StoreId -and $storeById.ContainsKey($vm.StoreId.ToLowerInvariant())) {
                $cand = $storeById[$vm.StoreId.ToLowerInvariant()]
            } elseif ($vm.FileName -and $storeByFile.ContainsKey($vm.FileName.ToLowerInvariant())) {
                $cand = $storeByFile[$vm.FileName.ToLowerInvariant()]
            }
            if (-not $cand -or $cand.framework -eq "vise") { continue }
            $isLeg = $legacySet.Contains([string]$vm.FileName)
            $instVer = [string]$vm.Version
            if (-not $instVer -and $localViper.installed.ContainsKey($cand.id)) {
                $instVer = [string]$localViper.installed[$cand.id].version
            }
            $needsUpd = $false
            if ($cand.version -and $instVer) {
                $needsUpd = ((Compare-BcSemVer $cand.version $instVer) -gt 0)
            } elseif ($isLeg -and $cand.sha256) {
                try {
                    $curSha = (Get-FileHash -LiteralPath $vm.FullPath -Algorithm SHA256).Hash.ToLowerInvariant()
                    $needsUpd = ($curSha -ne $cand.sha256.ToLowerInvariant())
                } catch {}
            }
            if ($needsUpd) {
                if ($isLeg) { [void]$matchedLegacy.Add([string]$vm.FileName) }
                $updates.Add([PSCustomObject]@{
                    Kind             = "viper"
                    Id               = [string]$cand.id
                    Name             = [string]$cand.name
                    File             = [string]$cand.file
                    InstalledVersion = if ($instVer) { $instVer } else { "legacy" }
                    LatestVersion    = [string]$cand.version
                    Enabled          = [bool]$vm.Enabled
                    IsLegacyPadHost  = $isLeg
                    UpdateKey        = "$($cand.id)@$($cand.version)"
                    Entry            = $cand
                })
            }
        }
        if (Get-Command Get-InstalledViseMods -ErrorAction SilentlyContinue) {
            $localVise = Read-ViseStoreState $RootDir
            foreach ($im in @(Get-InstalledViseMods $RootDir)) {
                $candV = $null
                if ($im.Id -and $storeById.ContainsKey($im.Id.ToLowerInvariant())) {
                    $candV = $storeById[$im.Id.ToLowerInvariant()]
                } elseif ($im.FileName -and $storeByFile.ContainsKey($im.FileName.ToLowerInvariant())) {
                    $candV = $storeByFile[$im.FileName.ToLowerInvariant()]
                }
                if (-not $candV -or $candV.framework -ne "vise") { continue }
                $instV = [string]$im.Version
                if (-not $instV -and $localVise.ContainsKey($candV.id)) {
                    $instV = [string]$localVise[$candV.id].version
                }
                if ($candV.version -and $instV -and ((Compare-BcSemVer $candV.version $instV) -gt 0)) {
                    $updates.Add([PSCustomObject]@{
                        Kind             = "vise"
                        Id               = [string]$candV.id
                        Name             = [string]$candV.name
                        File             = [string]$candV.file
                        InstalledVersion = $instV
                        LatestVersion    = [string]$candV.version
                        Enabled          = [bool]$im.Enabled
                        IsLegacyPadHost  = $false
                        UpdateKey        = "$($candV.id)@$($candV.version)"
                        Entry            = $candV
                    })
                }
            }
        }
    }

    $unmatchedLegacy = @()
    foreach ($lf in @($st.LegacyPadHostMods)) {
        if (-not $matchedLegacy.Contains([string]$lf)) {
            $unmatchedLegacy += [PSCustomObject]@{
                File      = [string]$lf
                UpdateKey = "legacy:$($lf.ToLowerInvariant())"
            }
        }
    }

    return [PSCustomObject]@{
        Updates         = @($updates.ToArray())
        UnmatchedLegacy = @($unmatchedLegacy)
        Count           = $updates.Count
        HasLegacyAlert  = ($unmatchedLegacy.Count -gt 0)
    }
}

function Get-PendingViperUpdates {
    param(
        [object]$Summary,
        [string[]]$IgnoredKeys = @()
    )
    if (-not $Summary) {
        return [PSCustomObject]@{ Updates = @(); UnmatchedLegacy = @(); AllKeys = @(); HasActionable = $false }
    }
    $pendUpd = @($Summary.Updates | Where-Object { -not (Test-BcUpdateKeyDismissed -IgnoredKeys $IgnoredKeys -Key $_.UpdateKey) })
    $pendLeg = @($Summary.UnmatchedLegacy | Where-Object { -not (Test-BcUpdateKeyDismissed -IgnoredKeys $IgnoredKeys -Key $_.UpdateKey) })
    $keys = New-Object System.Collections.Generic.List[string]
    foreach ($u in $pendUpd) { $keys.Add([string]$u.UpdateKey) }
    foreach ($l in $pendLeg) { $keys.Add([string]$l.UpdateKey) }
    return [PSCustomObject]@{
        Updates         = $pendUpd
        UnmatchedLegacy = $pendLeg
        AllKeys         = @($keys.ToArray())
        HasActionable   = (($pendUpd.Count + $pendLeg.Count) -gt 0)
    }
}

function Update-ViperModSet {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BinDir,
        [Parameter(Mandatory = $true)][object[]]$Items,
        [scriptblock]$OnProgress = $null
    )
    $updated = New-Object System.Collections.Generic.List[string]
    $failed = New-Object System.Collections.Generic.List[string]
    $idx = 0
    $total = $Items.Count
    foreach ($it in $Items) {
        $idx++
        if ($OnProgress) {
            & $OnProgress ("[$idx/$total] Updating $($it.Name) -> v$($it.LatestVersion)...") ([int]([Math]::Round(($idx - 1) * 100.0 / [Math]::Max(1, $total))))
        }
        try {
            if ($it.Kind -eq "framework") {
                [void](Install-ViperFramework -RootDir $RootDir -BinDir $BinDir -ManifestOverride $it.Entry -OnProgress $OnProgress)
            } else {
                [void](Install-ViperStoreMod -RootDir $RootDir -BinDir $BinDir -ModEntry $it.Entry -OnProgress $OnProgress)
                if (-not $it.Enabled) {
                    if ($it.Kind -eq "vise" -and (Get-Command Set-ViseModEnabled -ErrorAction SilentlyContinue)) {
                        [void](Set-ViseModEnabled -RootDir $RootDir -ModId $it.Id -Enabled $false)
                    } elseif ($it.Kind -eq "viper") {
                        [void](Set-ViperModEnabled -RootDir $RootDir -FileName $it.File -Enabled $false)
                    }
                }
            }
            $updated.Add("$($it.Name) v$($it.LatestVersion)")
        } catch {
            $failed.Add("$($it.Name): $($_.Exception.Message)")
        }
    }
    return [PSCustomObject]@{
        Updated = @($updated.ToArray())
        Failed  = @($failed.ToArray())
        Count   = $updated.Count
    }
}

function Get-ViperFrameworkStatus([string]$RootDir, [string]$BinDir) {
    $vp = Get-ViperPaths $RootDir
    $cfg = Get-ViperKeyConfig $BinDir
    $state = Read-ViperStateFile $RootDir
    $corePresent = (Test-Path -LiteralPath $vp.CoreDll -PathType Leaf) -and (Test-Path -LiteralPath $vp.CoreAsiDll -PathType Leaf)
    $stubStaged = Test-Path -LiteralPath $vp.StagedAsiDll -PathType Leaf
    $enabled = $corePresent -and ($state.enabled -or $stubStaged)
    $viperMods = @(Get-InstalledViperMods $RootDir)
    $userViperMods = @($viperMods | Where-Object { -not $_.IsFramework })
    $enabledUserViperMods = @($userViperMods | Where-Object { $_.Enabled })
    $viseMods = @(Get-InstalledViseMods $RootDir)
    $enabledViseMods = @($viseMods | Where-Object { $_.Enabled })
    $nativeMods = @(Get-InstalledNativeMods -RootDir $RootDir -BinDir $BinDir)
    $enabledNativeMods = @($nativeMods | Where-Object { $_.Enabled })
    $viseInstalled = (Test-Path -LiteralPath $vp.ViseCoreDll -PathType Leaf)
    $viseBoot = $viseInstalled -and (Test-Path -LiteralPath $vp.ViseBootMarker -PathType Leaf)
    $viseVerFile = Join-Path $vp.ViseDir ".vise-version.txt"
    $viseVer = if (Test-Path -LiteralPath $viseVerFile -PathType Leaf) { (Get-Content -LiteralPath $viseVerFile -Raw -ErrorAction SilentlyContinue).Trim() } else { "" }
    $hasManagerExe = Test-Path -LiteralPath $vp.ManagerExe -PathType Leaf
    $mgrVerFile = Join-Path $vp.ManagerDir ".version.txt"
    $mgrVer = if (Test-Path -LiteralPath $mgrVerFile -PathType Leaf) { (Get-Content -LiteralPath $mgrVerFile -Raw -ErrorAction SilentlyContinue).Trim() } else { "" }
    $needsCompatEnv = $true
    if ($state.version -and (Test-BcSemVerAtLeast -Actual $state.version -MinRequired $cfg.minNativeCompatVersion)) {
        $needsCompatEnv = $false
    }
    $uiHtmlMods = @($userViperMods | Where-Object { $_.Enabled -and $_.HasUiHtml } | Select-Object -ExpandProperty DisplayName)
    $anyUiHtml = ($uiHtmlMods.Count -gt 0)
    $activeCount = $enabledNativeMods.Count + $(if ($enabled) { $enabledUserViperMods.Count + $enabledViseMods.Count } else { 0 })
    $orphanViperMods = (-not $enabled) -and (($enabledUserViperMods.Count + $enabledViseMods.Count) -gt 0)
    $legacyPadHostMods = if ($enabledUserViperMods.Count -gt 0) { @(Get-LegacyViperPadHostMods $RootDir) } else { @() }
    return [PSCustomObject]@{
        Installed            = $corePresent
        Enabled              = $enabled
        StubStaged           = $stubStaged
        Version              = [string]$state.version
        Tag                  = [string]$state.tag
        Abi                  = [int]$state.abi
        AllowTelemetry       = [bool]$state.allowTelemetry
        AllowOverlayHost     = [bool]$state.allowOverlayHost
        StoreConsentSeen     = [bool]$state.storeConsentSeen
        NeedsCompatEnv       = $needsCompatEnv
        MinNativeCompatVer   = $cfg.minNativeCompatVersion
        ViseInstalled        = $viseInstalled
        ViseVersion          = $viseVer
        ViseBootActive       = $viseBoot
        ViseModCount         = $viseMods.Count
        EnabledViseModCount  = $enabledViseMods.Count
        HasManagerExe        = $hasManagerExe
        ManagerVersion       = $mgrVer
        ViperModCount        = $userViperMods.Count
        EnabledViperModCount = $enabledUserViperMods.Count
        NativeModCount       = $nativeMods.Count
        EnabledNativeCount   = $enabledNativeMods.Count
        ActiveTotalCount     = $activeCount
        OrphanViperMods      = $orphanViperMods
        AnyEnabledUiHtml     = $anyUiHtml
        UiHtmlMods           = $uiHtmlMods
        LegacyPadHostMods    = $legacyPadHostMods
        HasLegacyPadHost     = ($legacyPadHostMods.Count -gt 0)
        ViperHome            = $vp.ViperHome
        LegacyImport         = (Get-LegacyViperModsInfo $RootDir)
    }
}

function Expand-BcSafeZip {
    param(
        [Parameter(Mandatory = $true)][string]$ZipPath,
        [Parameter(Mandatory = $true)][string]$DestDir,
        [int64]$MaxTotalBytes = 268435456,
        [int]$MaxFiles = 2000
    )
    New-Item -ItemType Directory -Path $DestDir -Force | Out-Null
    $destFull = [System.IO.Path]::GetFullPath($DestDir).TrimEnd('\', '/') + "\"
    $zip = [System.IO.Compression.ZipFile]::OpenRead($ZipPath)
    $fileCount = 0
    [int64]$totalBytes = 0
    try {
        foreach ($entry in $zip.Entries) {
            if ([string]::IsNullOrEmpty($entry.Name)) { continue } # directory entry
            $fileCount++
            if ($fileCount -gt $MaxFiles) {
                throw "Archive exceeds file count limit ($MaxFiles files)."
            }
            $rawRel = $entry.FullName.Replace('/', '\').TrimStart('\')
            if ([string]::IsNullOrWhiteSpace($rawRel)) { continue }
            if ($rawRel -match '^[A-Za-z]:' -or $rawRel.Contains(':')) {
                throw "Archive entry contains unsafe drive/ADS specifier: $($entry.FullName)"
            }
            $segs = @($rawRel -split '\\')
            foreach ($seg in $segs) {
                if ($seg -eq ".." -or $seg -eq "." -or (Test-BcUnsafeFileName $seg)) {
                    throw "Archive entry contains unsafe path segment: $($entry.FullName)"
                }
            }
            $outPath = [System.IO.Path]::GetFullPath((Join-Path $DestDir $rawRel))
            if (-not $outPath.StartsWith($destFull, [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "Archive entry attempted path traversal (Zip-Slip): $($entry.FullName)"
            }
            $totalBytes += [int64]$entry.Length
            if ($totalBytes -gt $MaxTotalBytes) {
                throw "Archive uncompressed size exceeds limit ($([math]::Round($MaxTotalBytes / 1MB, 0)) MB)."
            }
            $parent = Split-Path -Parent $outPath
            if ($parent -and -not (Test-Path -LiteralPath $parent -PathType Container)) {
                New-Item -ItemType Directory -Path $parent -Force | Out-Null
            }
            [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $outPath, $true)
        }
    } finally {
        $zip.Dispose()
    }
    return [PSCustomObject]@{ Files = $fileCount; Bytes = $totalBytes }
}

function Get-BcModsTempRoot([string]$BaseRoot = "") {
    if (-not [string]::IsNullOrWhiteSpace($BaseRoot) -and (Test-Path -LiteralPath $BaseRoot -PathType Container)) {
        try {
            $cand = Join-Path $BaseRoot "tmp"
            if (-not (Test-Path -LiteralPath $cand -PathType Container)) {
                New-Item -ItemType Directory -Path $cand -Force -ErrorAction Stop | Out-Null
            }
            $probe = Join-Path $cand (".bc-w-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
            [System.IO.File]::WriteAllText($probe, "", [System.Text.UTF8Encoding]::new($false))
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
            return $cand
        } catch {}
    }
    return [System.IO.Path]::GetTempPath()
}

function Inspect-LocalModSource([string]$SourcePath, [string]$RootDir) {
    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) {
        throw "Selected mod file does not exist: $SourcePath"
    }
    $leaf = Split-Path -Leaf $SourcePath
    $ext = [System.IO.Path]::GetExtension($leaf).ToLowerInvariant()
    $stagingDir = Join-Path (Get-BcModsTempRoot $RootDir) ("bc-mod-stage-" + [Guid]::NewGuid().ToString("N").Substring(0, 10))
    New-Item -ItemType Directory -Path $stagingDir -Force | Out-Null

    $warnings = New-Object System.Collections.Generic.List[string]
    $rows = New-Object System.Collections.Generic.List[object]
    $readmeText = ""
    $blockingError = ""
    $detectedSummary = "Unknown"

    $proxyNames = @(
        "winmm.dll", "d3d12.dll", "dxgi.dll", "version.dll", "xinput1_4.dll", "dinput8.dll",
        "nvapi64.dll", "d3d12core.dll", "d3d12sdklayers.dll", "dxcompiler.dll", "dxil.dll",
        "nvngx_dlss.dll", "nvngx_dlssg.dll", "nvngx_dlssd.dll", "sdl3.dll"
    )
    $scriptExts = @(".exe", ".bat", ".cmd", ".ps1", ".vbs", ".msi", ".scr", ".com")
    $sourceExts = @(".rs", ".c", ".cc", ".cpp", ".h", ".hpp", ".cs", ".py", ".ts", ".js")
    $shaderExts = @(".dxil", ".views", ".interface")
    $assetExts = @(".rpf", ".ytd", ".ydr", ".yft", ".ydd", ".ymap", ".ytyp", ".meta", ".dds")

    $allFiles = New-Object System.Collections.Generic.List[object]
    try {
        if ($ext -eq ".zip") {
            [void](Expand-BcSafeZip -ZipPath $SourcePath -DestDir $stagingDir)
            $rootEntries = @(Get-ChildItem -LiteralPath $stagingDir -Force | Where-Object { $_.Name -notin @("__MACOSX", ".DS_Store", "Thumbs.db") })
            $scanRoot = $stagingDir
            if ($rootEntries.Count -eq 1 -and $rootEntries[0].PSIsContainer) {
                $scanRoot = $rootEntries[0].FullName
            }
            foreach ($f in (Get-ChildItem -LiteralPath $scanRoot -Recurse -File -ErrorAction SilentlyContinue | Sort-Object FullName)) {
                $rel = $f.FullName.Substring($scanRoot.Length + 1).Replace('\', '/')
                if ($rel -match '(^|/)__MACOSX(/|$)' -or $f.Name.StartsWith("._") -or $f.Name -in @(".DS_Store", "Thumbs.db")) { continue }
                $allFiles.Add([PSCustomObject]@{ FullPath = $f.FullName; RelPath = $rel; Leaf = $f.Name; Ext = $f.Extension.ToLowerInvariant(); Length = [int64]$f.Length })
            }
        } elseif ($ext -in @(".7z", ".rar")) {
            $blockingError = "Unsupported archive format '$ext'. Extract the .dll or .asi files first (or repack as .zip) and drag them in."
        } else {
            $dst = Join-Path $stagingDir $leaf
            Copy-Item -LiteralPath $SourcePath -Destination $dst -Force
            $fi = Get-Item -LiteralPath $dst
            $allFiles.Add([PSCustomObject]@{ FullPath = $dst; RelPath = $leaf; Leaf = $leaf; Ext = $ext; Length = [int64]$fi.Length })
        }

        if (-not $blockingError) {
            # Pick first README for safe plain-text viewing
            $rm = $allFiles | Where-Object { $_.Leaf -match '(?i)^(readme|install|instructions|changelog).*\.(txt|md)$' } | Select-Object -First 1
            if ($rm -and $rm.Length -le 262144) {
                try { $readmeText = [System.IO.File]::ReadAllText($rm.FullName, [System.Text.Encoding]::UTF8) } catch {}
            }

            $saveHits = @($allFiles | Where-Object { $_.Leaf -match '(?i)^SARC[0-9A-F]{4}' })
            $shaderHits = @($allFiles | Where-Object { $_.Ext -in $shaderExts })
            $binHits = @($allFiles | Where-Object { $_.Ext -in @(".dll", ".asi", ".luau", ".exe") })
            $srcHits = @($allFiles | Where-Object { $_.Ext -in $sourceExts -or $_.Leaf -in @("Cargo.toml", "CMakeLists.txt") })
            $assetHits = @($allFiles | Where-Object { $_.Ext -in $assetExts })

            if ($saveHits.Count -gt 0 -and $binHits.Count -eq 0) {
                $blockingError = "This looks like a game save-file archive (SARC*). Use 'Manage Saves...' on Tab 1 instead of the Mod Manager."
            } elseif ($shaderHits.Count -gt 0 -and $binHits.Count -eq 0) {
                $blockingError = "This archive contains shader replacement files (.dxil/.views/.interface). Refusing to overwrite bin\shader-replace\ (which would trip foreign-shader checks and break on updates)."
            } elseif ($binHits.Count -eq 0 -and $srcHits.Count -gt 0) {
                $blockingError = "This archive contains source code only (no compiled .dll or .asi). Download the compiled release file from the mod's GitHub Releases page instead of 'Download ZIP'."
            } elseif ($binHits.Count -eq 0 -and $assetHits.Count -gt 0) {
                $blockingError = "This archive contains raw asset/RPF files with no .dll/.asi mod loader. ButterCream does not load loose .rpf overrides directly (use a VISE VFS mod from the Verified Store instead)."
            }
        }

        $viperCount = 0; $nativeCount = 0; $zroxDetected = $false; $hasX64Folder = $false
        if (-not $blockingError) {
            $hasX64Folder = (@($allFiles | Where-Object { $_.RelPath -match '(?i)(^|/)(x64|win64|amd64)/' }).Count -gt 0)
            foreach ($f in $allFiles) {
                if ($f.Ext -in @(".pdb", ".md", ".txt", ".license") -or $f.Leaf -match '(?i)^(license|copying|notice)') { continue }
                $sha = (Get-FileHash -LiteralPath $f.FullPath -Algorithm SHA256).Hash.ToLowerInvariant()
                $role = "File"
                $target = "Skip"
                $include = $false
                $rowWarn = ""

                if ($f.Ext -in @(".dll", ".asi", ".exe")) {
                    $bytes = [System.IO.File]::ReadAllBytes($f.FullPath)
                    Ensure-BcModTools
                    $pe = [BcModTools]::InspectPe($bytes)
                    $lname = $f.Leaf.ToLowerInvariant()

                    if (-not $pe.IsValidPe) {
                        $role = "Invalid PE"
                        $rowWarn = "Not a valid Windows PE binary ($($pe.Error))."
                    } elseif (-not $pe.IsX64) {
                        $role = "Wrong Arch (0x$('{0:X4}' -f $pe.Machine))"
                        $rowWarn = "Not a 64-bit x64 binary - skipped."
                    } elseif ($f.Ext -eq ".exe") {
                        if ($pe.HasEmbeddedViperMagic -or $lname -match 'z-?rox') {
                            $zroxDetected = $true
                            $role = "Z-ROX Bundled EXE"
                            $rowWarn = "Z-ROX.exe is replaced by VIper Trainer (F4) inside ButterCream - use 'Install VIper Framework + F4 Trainer' instead."
                        } else {
                            $role = "Executable (.exe)"
                            $rowWarn = "Executables are never auto-run or installed to mods\."
                        }
                    } elseif ($pe.HasZroxLink -and $pe.EntryPointRva -eq 0) {
                        $zroxDetected = $true
                        $role = "Legacy Z-ROX DLL"
                        $rowWarn = "Legacy Z-ROX DLL (exports ZROX_LINK). Use VIper Framework + VIper Trainer (F4) for full ButterCream mod support."
                    } elseif ($pe.HasViperLink -and $pe.EntryPointRva -eq 0) {
                        if ($pe.HasImports -or $pe.HasTls) {
                            $role = "VIper DLL (Non-Standard)"
                            $rowWarn = "Failed strict VIper PE invariants (imports=$($pe.HasImports), tls=$($pe.HasTls))."
                            $target = "viper\mods\"
                            $include = $false
                        } else {
                            $role = "VIper Mod (.dll)"
                            $target = "viper\mods\"
                            $include = $true
                            $viperCount++
                        }
                    } elseif ($lname -in $proxyNames -or $lname -match '^(vcruntime|msvcp)\d') {
                        $role = "System / Proxy DLL"
                        $rowWarn = "System or hook proxy DLL - skipped by default to avoid breaking ButterCream."
                        $target = "Skip"
                        $include = $false
                    } elseif ($hasX64Folder -and $f.RelPath -match '(?i)(^|/)(x86|win32)/') {
                        $role = "32-bit Variant"
                        $rowWarn = "Skipped because an x64 build is present."
                        $target = "Skip"
                        $include = $false
                    } elseif ($lname -eq "viper_asi.dll") {
                        $role = "VIper Loader Stub"
                        $rowWarn = "Managed automatically by 'Install VIper Framework'."
                        $target = "Skip"
                        $include = $false
                    } elseif ($f.Ext -eq ".asi") {
                        $role = "ASI Plugin (.asi)"
                        $target = "mods\"
                        $include = $true
                        $nativeCount++
                    } else {
                        $role = "Native Mod (.dll)"
                        $target = "mods\"
                        $include = $true
                        $nativeCount++
                    }
                } elseif ($f.Ext -in @(".toml", ".ini", ".json", ".cfg", ".html")) {
                    $role = if ($f.Ext -eq ".html" -and $f.Leaf.EndsWith(".ui.html", [System.StringComparison]::OrdinalIgnoreCase)) { "VIper UI Config" } else { "Config File" }
                    # Destination resolved after scanning DLLs
                    $target = "auto-cfg"
                    $include = $true
                } elseif ($f.Ext -in $scriptExts) {
                    $role = "Script / Installer"
                    $rowWarn = "Scripts are never executed or installed automatically."
                    $target = "Skip"
                    $include = $false
                } elseif ($f.Ext -eq ".luau") {
                    $role = "VISE Luau Script"
                    $target = "viper\vise\scripts\"
                    $include = $true
                    $warnings.Add("Luau scripts require VISE runtime (supported via VIper Verified Store / VISE).")
                } else {
                    $role = "Other ($($f.Ext))"
                    $target = "Skip"
                    $include = $false
                }

                $rows.Add([PSCustomObject]@{
                    RelPath      = $f.RelPath
                    FullPath     = $f.FullPath
                    LeafName     = $f.Leaf
                    SizeBytes    = $f.Length
                    Sha256       = $sha
                    DetectedRole = $role
                    Target       = $target
                    Include      = $include
                    Warning      = $rowWarn
                })
            }

            # Resolve config file destinations based on dominant mod type
            $cfgDest = if ($viperCount -gt 0 -and $nativeCount -eq 0) { "viper\mods\" } elseif ($nativeCount -gt 0) { "mods\" } else { "Skip" }
            foreach ($r in $rows) {
                if ($r.Target -eq "auto-cfg") {
                    $r.Target = $cfgDest
                    if ($cfgDest -eq "Skip") { $r.Include = $false }
                }
            }

            if ($zroxDetected -and $viperCount -eq 0 -and $nativeCount -eq 0) {
                $detectedSummary = "Legacy Z-ROX Trainer (Recommend VIper Trainer F4)"
                $warnings.Add("Z-ROX uses the legacy ZROX_LINK export. ButterCream Launcher integrates VIper Framework + VIper Trainer (F4), Z-ROX's official in-memory successor, with 1-click install and 140+ compatible mods.")
            } elseif ($viperCount -gt 0 -and $nativeCount -eq 0) {
                $detectedSummary = "VIper Mod ($viperCount DLL)"
            } elseif ($nativeCount -gt 0 -and $viperCount -eq 0) {
                $detectedSummary = "Native ButterCream Mod ($nativeCount file(s))"
            } elseif ($viperCount -gt 0 -and $nativeCount -gt 0) {
                $detectedSummary = "Mixed Archive ($viperCount VIper + $nativeCount Native)"
            } else {
                $detectedSummary = "No Installable Mods Found"
            }

            if ($rows.Count -eq 0 -and -not $blockingError) {
                $blockingError = "No installable mod files (.dll / .asi / .luau) were found in '$leaf'."
            }
        }
    } catch {
        $blockingError = $_.Exception.Message
    }

    return [PSCustomObject]@{
        SourcePath      = $SourcePath
        SourceName      = $leaf
        StagingDir      = $stagingDir
        Summary         = $detectedSummary
        BlockingError   = $blockingError
        Warnings        = $warnings.ToArray()
        ReadmeText      = $readmeText
        HasViperMods    = ($viperCount -gt 0)
        HasNativeMods   = ($nativeCount -gt 0)
        IsLegacyZrox    = $zroxDetected
        Rows            = $rows.ToArray()
    }
}

function Apply-LocalModPlan([object]$Plan, [string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $installed = New-Object System.Collections.Generic.List[string]
    $installedViper = $false
    foreach ($r in @($Plan.Rows)) {
        if (-not $r.Include -or $r.Target -eq "Skip") { continue }
        if (Test-BcUnsafeFileName $r.LeafName) { throw "Refusing unsafe filename: $($r.LeafName)" }
        $dstDir = switch ($r.Target) {
            "viper\mods\"         { $installedViper = $true; Ensure-ViperSafeDefaults $RootDir; $vp.ViperModsDir }
            "mods\"               { New-Item -ItemType Directory -Path $vp.NativeModsDir -Force | Out-Null; $vp.NativeModsDir }
            "viper\vise\scripts\" { $installedViper = $true; Ensure-ViperSafeDefaults $RootDir; $sd = Join-Path $vp.ViseDir "scripts"; New-Item -ItemType Directory -Path $sd -Force | Out-Null; $sd }
            default               { continue }
        }
        $dst = Join-Path $dstDir $r.LeafName
        Copy-Item -LiteralPath $r.FullPath -Destination $dst -Force
        $installed.Add("$($r.Target)$($r.LeafName)")
    }
    if (Test-Path -LiteralPath $vp.ViseCoreDll -PathType Leaf) {
        [void](Update-ViseBootMarker $RootDir)
    }
    if ($Plan.StagingDir -and (Test-Path -LiteralPath $Plan.StagingDir -PathType Container)) {
        Remove-Item -LiteralPath $Plan.StagingDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    return [PSCustomObject]@{
        Installed      = $installed.ToArray()
        InstalledViper = $installedViper
    }
}

function Cleanup-LocalModPlan([object]$Plan) {
    if ($Plan -and $Plan.StagingDir -and (Test-Path -LiteralPath $Plan.StagingDir -PathType Container)) {
        Remove-Item -LiteralPath $Plan.StagingDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Read-ViperSessionStatus {
    param(
        [string]$RootDir,
        [int]$GamePid = 0,
        [datetime]$AfterUtc = [datetime]::MinValue
    )
    $vp = Get-ViperPaths $RootDir
    $empty = [PSCustomObject]@{
        Found       = $false
        Pid         = 0
        State       = ""
        CoreVersion = ""
        GameBuildOk = $false
        ViseState   = ""
        ModsLoaded  = @()
        ModsRefused = @()
        StatusPath  = ""
    }
    if (-not (Test-Path -LiteralPath $vp.StatusDir -PathType Container)) { return $empty }
    $cand = $null
    if ($GamePid -gt 0) {
        $exact = Join-Path $vp.StatusDir ("$GamePid.json")
        if (Test-Path -LiteralPath $exact -PathType Leaf) { $cand = Get-Item -LiteralPath $exact }
    }
    if (-not $cand) {
        $cand = Get-ChildItem -LiteralPath $vp.StatusDir -Filter "*.json" -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
        if ($cand -and $AfterUtc -gt [datetime]::MinValue -and $cand.LastWriteTimeUtc -lt $AfterUtc.AddSeconds(-5)) {
            return $empty
        }
    }
    if (-not $cand) { return $empty }
    try {
        $obj = (Get-Content -LiteralPath $cand.FullName -Raw -ErrorAction Stop) | ConvertFrom-Json
        $loaded = @()
        if ($obj.mods_loaded) {
            $loaded = @($obj.mods_loaded | ForEach-Object { [string]$_ } | Where-Object { -not $_.Equals("viper_hotload.dll", [System.StringComparison]::OrdinalIgnoreCase) })
        }
        $refused = @()
        if ($obj.mods_refused) {
            $refused = @($obj.mods_refused | ForEach-Object { "$($_.name): $($_.why)" })
        }
        return [PSCustomObject]@{
            Found       = $true
            Pid         = [int]$obj.pid
            State       = [string]$obj.state
            CoreVersion = [string]$obj.core_version
            GameBuildOk = [bool]$obj.game_build_ok
            ViseState   = if ($obj.vise_state) { [string]$obj.vise_state } else { "" }
            ModsLoaded  = $loaded
            ModsRefused = $refused
            StatusPath  = $cand.FullName
        }
    } catch {
        return $empty
    }
}

# ==============================================================================
# PHASE L3: ED25519-VERIFIED VIPER STORE + ON-DEMAND VISE BOOTSTRAP
# ==============================================================================

function Read-ViperStoreLocalState([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $st = [PSCustomObject]@{
        serial    = [int64]0
        installed = @{}
    }
    if (-not (Test-Path -LiteralPath $vp.ViperStoreState -PathType Leaf)) { return $st }
    try {
        $curId = ""
        foreach ($raw in (Get-Content -LiteralPath $vp.ViperStoreState -ErrorAction SilentlyContinue)) {
            $t = $raw.Trim()
            if ([string]::IsNullOrWhiteSpace($t) -or $t.StartsWith("#")) { continue }
            if ($t -match '^serial\s*=\s*(\d+)$' -and -not $curId) {
                $st.serial = [int64]$Matches[1]
            } elseif ($t -match '^\[installed\.([^\]]+)\]$') {
                $curId = $Matches[1].Trim().Trim('"')
                $st.installed[$curId] = [PSCustomObject]@{ file = ""; version = ""; sha256 = "" }
            } elseif ($t.StartsWith("[")) {
                $curId = ""
            } elseif ($curId -and $t -match '^([A-Za-z0-9_]+)\s*=\s*"([^"]*)"$') {
                $k = $Matches[1]; $v = $Matches[2]
                if ($k -eq "file") { $st.installed[$curId].file = $v }
                elseif ($k -eq "version") { $st.installed[$curId].version = $v }
                elseif ($k -eq "sha256") { $st.installed[$curId].sha256 = $v.ToLowerInvariant() }
            }
        }
    } catch {}
    return $st
}

function Save-ViperStoreLocalState([string]$RootDir, [object]$State) {
    $vp = Get-ViperPaths $RootDir
    New-Item -ItemType Directory -Path $vp.ViperModsDir -Force | Out-Null
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("serial = $([int64]$State.serial)")
    foreach ($id in ($State.installed.Keys | Sort-Object)) {
        $e = $State.installed[$id]
        if (-not $e -or [string]::IsNullOrWhiteSpace($e.file)) { continue }
        $safeId = if ($id -match '^[A-Za-z0-9_-]+$') { $id } else { '"' + $id.Replace('"', '') + '"' }
        $lines.Add("")
        $lines.Add("[installed.$safeId]")
        $lines.Add('file = "' + $e.file.Replace('\', '\\').Replace('"', '\"') + '"')
        $lines.Add('version = "' + ([string]$e.version).Replace('"', '\"') + '"')
        $lines.Add('sha256 = "' + ([string]$e.sha256).ToLowerInvariant() + '"')
    }
    Write-BcModFileAtomic -Path $vp.ViperStoreState -Content (($lines -join "`r`n") + "`r`n")
}

function Enforce-ViperStoreRevocations([string]$RootDir, [object]$StoreIndex) {
    $vp = Get-ViperPaths $RootDir
    $disabledList = New-Object System.Collections.Generic.List[string]
    if (-not $StoreIndex -or -not $StoreIndex.revoked -or $StoreIndex.revoked.Count -eq 0) { return @() }
    if (-not (Test-Path -LiteralPath $vp.ViperModsDir -PathType Container)) { return @() }
    $revMap = @{}
    foreach ($rv in $StoreIndex.revoked) {
        if ($rv.sha256) { $revMap[$rv.sha256.ToLowerInvariant()] = [string]$rv.reason }
    }
    if ($revMap.Count -eq 0) { return @() }
    foreach ($fi in (Get-ChildItem -LiteralPath $vp.ViperModsDir -Filter "*.dll" -File -ErrorAction SilentlyContinue)) {
        try {
            $h = (Get-FileHash -LiteralPath $fi.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($revMap.ContainsKey($h)) {
                New-Item -ItemType Directory -Path $vp.ViperDisabledDir -Force | Out-Null
                $dst = Join-Path $vp.ViperDisabledDir $fi.Name
                if (Test-Path -LiteralPath $dst -PathType Leaf) { Remove-Item -LiteralPath $dst -Force }
                Move-Item -LiteralPath $fi.FullName -Destination $dst -Force
                $disabledList.Add("$($fi.Name) ($($revMap[$h]))")
            }
        } catch {}
    }
    return $disabledList.ToArray()
}

function Get-ViperStoreReplacementNotices([string]$RootDir, [object]$StoreIndex) {
    $vp = Get-ViperPaths $RootDir
    $notices = New-Object System.Collections.Generic.List[object]
    if (-not $StoreIndex -or -not $StoreIndex.replaced -or $StoreIndex.replaced.Count -eq 0) { return @() }
    if (-not (Test-Path -LiteralPath $vp.ViperModsDir -PathType Container)) { return @() }
    foreach ($rp in $StoreIndex.replaced) {
        if ([string]::IsNullOrWhiteSpace($rp.file)) { continue }
        foreach ($candName in @($rp.file, ($rp.file + ".disabled"))) {
            $p = Join-Path $vp.ViperModsDir $candName
            if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { continue }
            try {
                $h = (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($rp.sha256s -contains $h) {
                    $notices.Add([PSCustomObject]@{
                        OldId      = $rp.id
                        OldName    = $rp.name
                        OldFile    = $rp.file
                        ReplacedBy = $rp.replaced_by
                        Reason     = $rp.reason
                    })
                    break
                }
            } catch {}
        }
    }
    return $notices.ToArray()
}

function Get-VerifiedViperStoreIndex {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BinDir,
        [switch]$ForceRefresh
    )
    $vp = Get-ViperPaths $RootDir
    $cfg = Get-ViperKeyConfig $BinDir
    New-Item -ItemType Directory -Path $vp.StoreCacheDir -Force | Out-Null

    $cacheDoc = Join-Path $vp.StoreCacheDir "store-v1.toml"
    $cacheSig = Join-Path $vp.StoreCacheDir "store-v1.toml.sig"
    $serialFile = Join-Path $vp.StoreCacheDir "serial.txt"
    [int64]$minSerial = 0
    if (Test-Path -LiteralPath $serialFile -PathType Leaf) {
        try { $minSerial = [int64]((Get-Content -LiteralPath $serialFile -Raw).Trim()) } catch {}
    }
    $localState = Read-ViperStoreLocalState $RootDir
    if ($localState.serial -gt $minSerial) { $minSerial = $localState.serial }

    # Reuse recent (< 15 min) verified cache when not forced
    if (-not $ForceRefresh -and (Test-Path -LiteralPath $cacheDoc -PathType Leaf) -and (Test-Path -LiteralPath $cacheSig -PathType Leaf)) {
        try {
            $ageMin = ((Get-Date) - (Get-Item -LiteralPath $cacheDoc).LastWriteTime).TotalMinutes
            if ($ageMin -lt 15) {
                $cBytes = [System.IO.File]::ReadAllBytes($cacheDoc)
                $cSig = [System.IO.File]::ReadAllText($cacheSig, [System.Text.Encoding]::UTF8)
                $cChk = Test-ViperStoreIndex -DocBytes $cBytes -SigText $cSig -StoreKeys $cfg.storeKeys -MinSerial $minSerial
                if ($cChk.Valid) {
                    $rev = @(Enforce-ViperStoreRevocations -RootDir $RootDir -StoreIndex $cChk.Index)
                    $rep = @(Get-ViperStoreReplacementNotices -RootDir $RootDir -StoreIndex $cChk.Index)
                    return [PSCustomObject]@{
                        Ok           = $true
                        FromCache    = $true
                        Source       = "cache"
                        Index        = $cChk.Index
                        RevokedFound = $rev
                        Replacements = $rep
                        Error        = ""
                    }
                }
            }
        } catch {}
    }

    $sources = @(
        @{ Name = "GitHub (viper-community/viper)"; Base = "https://github.com/$($cfg.frameworkRepo)/releases/latest/download" },
        @{ Name = "VIper Mirror (viper-mods.com)"; Base = $cfg.mirrorBaseUrl.TrimEnd('/') }
    )
    $lastErr = ""
    foreach ($src in $sources) {
        try {
            $docBytes = Invoke-BcHttpsGetBytes -Url ($src.Base + "/store-v1.toml") -MaxBytes 4194304
            $sigBytes = Invoke-BcHttpsGetBytes -Url ($src.Base + "/store-v1.toml.sig") -MaxBytes 4096
            $sigText = [System.Text.Encoding]::UTF8.GetString($sigBytes)
            $chk = Test-ViperStoreIndex -DocBytes $docBytes -SigText $sigText -StoreKeys $cfg.storeKeys -MinSerial $minSerial
            if (-not $chk.Valid) {
                $lastErr = "$($src.Name): $($chk.Error)"
                continue
            }
            [System.IO.File]::WriteAllBytes($cacheDoc, $docBytes)
            Write-BcModFileAtomic -Path $cacheSig -Content $sigText
            if ($chk.Index.serial -gt $minSerial) {
                Write-BcModFileAtomic -Path $serialFile -Content ("$($chk.Index.serial)`r`n")
                $localState.serial = $chk.Index.serial
                if (Test-Path -LiteralPath $vp.ViperModsDir -PathType Container) {
                    Save-ViperStoreLocalState -RootDir $RootDir -State $localState
                }
            }
            $rev = @(Enforce-ViperStoreRevocations -RootDir $RootDir -StoreIndex $chk.Index)
            $rep = @(Get-ViperStoreReplacementNotices -RootDir $RootDir -StoreIndex $chk.Index)
            return [PSCustomObject]@{
                Ok           = $true
                FromCache    = $false
                Source       = $src.Name
                Index        = $chk.Index
                RevokedFound = $rev
                Replacements = $rep
                Error        = ""
            }
        } catch {
            $lastErr = "$($src.Name): $($_.Exception.Message)"
        }
    }

    # Offline fallback to previously verified cache (even if > 15 min, still Ed25519 + expiry checked)
    if ((Test-Path -LiteralPath $cacheDoc -PathType Leaf) -and (Test-Path -LiteralPath $cacheSig -PathType Leaf)) {
        try {
            $cBytes = [System.IO.File]::ReadAllBytes($cacheDoc)
            $cSig = [System.IO.File]::ReadAllText($cacheSig, [System.Text.Encoding]::UTF8)
            $cChk = Test-ViperStoreIndex -DocBytes $cBytes -SigText $cSig -StoreKeys $cfg.storeKeys -MinSerial $minSerial
            if ($cChk.Valid) {
                return [PSCustomObject]@{
                    Ok           = $true
                    FromCache    = $true
                    Source       = "offline-cache"
                    Index        = $cChk.Index
                    RevokedFound = @()
                    Replacements = @()
                    Error        = $lastErr
                }
            }
        } catch {}
    }

    return [PSCustomObject]@{
        Ok           = $false
        FromCache    = $false
        Source       = ""
        Index        = $null
        RevokedFound = @()
        Replacements = @()
        Error        = if ($lastErr) { $lastErr } else { "Could not fetch verified store-v1.toml." }
    }
}

function Read-ViseStoreState([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $p = Join-Path $vp.ViseDir ".bc-vise-mods.json"
    $map = @{}
    if (-not (Test-Path -LiteralPath $p -PathType Leaf)) { return $map }
    try {
        $parsed = (Get-Content -LiteralPath $p -Raw -ErrorAction Stop) | ConvertFrom-Json
        if ($parsed) {
            foreach ($prop in $parsed.PSObject.Properties) { $map[$prop.Name] = $prop.Value }
        }
    } catch {}
    return $map
}

function Save-ViseStoreState([string]$RootDir, [hashtable]$Map) {
    $vp = Get-ViperPaths $RootDir
    New-Item -ItemType Directory -Path $vp.ViseDir -Force | Out-Null
    $p = Join-Path $vp.ViseDir ".bc-vise-mods.json"
    $json = ($Map | ConvertTo-Json -Depth 5)
    Write-BcModFileAtomic -Path $p -Content $json
}

function Update-ViseBootMarker([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    if (-not (Test-Path -LiteralPath $vp.ViseCoreDll -PathType Leaf)) {
        if (Test-Path -LiteralPath $vp.ViseBootMarker -PathType Leaf) {
            Remove-Item -LiteralPath $vp.ViseBootMarker -Force -ErrorAction SilentlyContinue
        }
        return $false
    }
    $mods = @(Get-InstalledViseMods $RootDir)
    $anyEnabled = (@($mods | Where-Object { $_.Enabled }).Count -gt 0)
    if ($anyEnabled) {
        Write-BcModFileAtomic -Path $vp.ViseBootMarker -Content "boot=1`r`n"
    } elseif (Test-Path -LiteralPath $vp.ViseBootMarker -PathType Leaf) {
        Remove-Item -LiteralPath $vp.ViseBootMarker -Force -ErrorAction SilentlyContinue
    }
    return $anyEnabled
}

function Install-ViseRuntime {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BinDir,
        [scriptblock]$OnProgress = $null
    )
    $vp = Get-ViperPaths $RootDir
    $cfg = Get-ViperKeyConfig $BinDir
    New-Item -ItemType Directory -Path $vp.ViseDir, $vp.DownloadsDir -Force | Out-Null
    if ($OnProgress) { & $OnProgress "Checking latest official VISE release ($($cfg.viseRepo))..." 10 }

    $relUrl = "https://api.github.com/repos/$($cfg.viseRepo)/releases/latest"
    $zipUrl = ""
    $zipName = ""
    $sumsUrl = ""
    $tag = ""
    try {
        $relBytes = Invoke-BcHttpsGetBytes -Url $relUrl -MaxBytes 1048576
        $rel = ([System.Text.Encoding]::UTF8.GetString($relBytes)) | ConvertFrom-Json
        $tag = [string]$rel.tag_name
        foreach ($a in @($rel.assets)) {
            $an = [string]$a.name
            if ($an -match '(?i)^VISE-Runner-Bundle-.*windows-x64\.zip$') {
                $zipUrl = [string]$a.browser_download_url
                $zipName = $an
            } elseif ($an -ieq "SHA256SUMS.txt") {
                $sumsUrl = [string]$a.browser_download_url
            }
        }
    } catch {
        # Mirror fallback if GitHub API is rate-limited
        $mBytes = Invoke-BcHttpsGetBytes -Url ($cfg.mirrorBaseUrl.TrimEnd('/') + "/vise/latest.json") -MaxBytes 262144
        $mj = ([System.Text.Encoding]::UTF8.GetString($mBytes)) | ConvertFrom-Json
        $tag = [string]$mj.tag
        $zipUrl = [string]$mj.zipUrl
        $zipName = [string]$mj.zipName
        $sumsUrl = [string]$mj.sha256sumsUrl
    }
    if ([string]::IsNullOrWhiteSpace($zipUrl)) {
        throw "Could not locate VISE Windows Runner Bundle ZIP from $($cfg.viseRepo)."
    }

    $wantSha = ""
    if (-not [string]::IsNullOrWhiteSpace($sumsUrl)) {
        try {
            $sumBytes = Invoke-BcHttpsGetBytes -Url $sumsUrl -MaxBytes 65536
            $sumText = [System.Text.Encoding]::UTF8.GetString($sumBytes)
            foreach ($ln in ($sumText -split "`r?`n")) {
                if ($ln -match '^\s*([0-9a-fA-F]{64})\s+\*?([^\s]+)\s*$') {
                    if ($Matches[2].Trim() -ieq $zipName) {
                        $wantSha = $Matches[1].ToLowerInvariant()
                        break
                    }
                }
            }
        } catch {}
    }

    $tmpDir = Join-Path (Get-BcModsTempRoot $RootDir) ("bc-vise-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
    New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null
    try {
        $zipPath = Join-Path $tmpDir $zipName
        if ($OnProgress) { & $OnProgress "Downloading $zipName ($tag)..." 35 }
        [void](Invoke-BcHttpsStreamDownload -Url $zipUrl -DestPath $zipPath -DownloadsDir $vp.DownloadsDir -ExpectedSha256 $wantSha -MaxBytes 134217728)

        $extDir = Join-Path $tmpDir "extracted"
        if ($OnProgress) { & $OnProgress "Extracting VISE runtime into .\viper\vise\..." 75 }
        [void](Expand-BcSafeZip -ZipPath $zipPath -DestDir $extDir -MaxTotalBytes 268435456 -MaxFiles 2000)

        $rootItems = @(Get-ChildItem -LiteralPath $extDir -Force)
        $srcRoot = if ($rootItems.Count -eq 1 -and $rootItems[0].PSIsContainer) { $rootItems[0].FullName } else { $extDir }

        # Copy VISE payload into .\viper\vise\ (NEVER copy xinput1_4.dll proxy - viper_core bootstraps vise_core.dll directly!)
        $pluginsDir = Join-Path $vp.ViseDir "plugins"
        $pluginsDis = Join-Path $pluginsDir ".disabled"
        $scriptsDir = Join-Path $vp.ViseDir "scripts"
        $vfsModsDir = Join-Path $vp.ViseDir "mods"
        New-Item -ItemType Directory -Path $pluginsDir, $pluginsDis, $scriptsDir, $vfsModsDir -Force | Out-Null

        $skipBundledConflict = @("vise-menu.asi", "vise-mnk.asi", "vise-console.asi", "hello.asi")
        foreach ($f in (Get-ChildItem -LiteralPath $srcRoot -Recurse -File)) {
            $rel = $f.FullName.Substring($srcRoot.Length + 1)
            $leaf = $f.Name
            if ($leaf -ieq "xinput1_4.dll") { continue }
            if ($leaf -ieq "vise.ini" -and (Test-Path -LiteralPath (Join-Path $vp.ViseDir "vise.ini") -PathType Leaf)) { continue }
            if ($rel -match '(?i)^plugins\\([^\\]+)$' -and ($skipBundledConflict -contains $leaf.ToLowerInvariant())) {
                Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $pluginsDis $leaf) -Force
                continue
            }
            $dst = Join-Path $vp.ViseDir $rel
            $dp = Split-Path -Parent $dst
            if ($dp -and -not (Test-Path -LiteralPath $dp -PathType Container)) { New-Item -ItemType Directory -Path $dp -Force | Out-Null }
            Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
        }

        if (-not (Test-Path -LiteralPath $vp.ViseCoreDll -PathType Leaf)) {
            throw "VISE archive did not contain vise_core.dll."
        }
        $viseIni = Join-Path $vp.ViseDir "vise.ini"
        if (-not (Test-Path -LiteralPath $viseIni -PathType Leaf)) {
            $defIni = @(
                "[vise]"
                "enable_overlay = true"
                "enable_luau_watch = true"
                "enable_plugin_watch = true"
                "plugins_dir = plugins"
                "scripts_dir = scripts"
                ""
                "[luau]"
                "max_scripts = 32"
                ""
            ) -join "`r`n"
            Write-BcModFileAtomic -Path $viseIni -Content $defIni
        }
        Write-BcModFileAtomic -Path (Join-Path $vp.ViseDir ".vise-version.txt") -Content ($tag + "`r`n")
        if ($OnProgress) { & $OnProgress "VISE $tag ready in .\viper\vise\." 100 }
        return [PSCustomObject]@{ Ok = $true; Version = $tag; CoreDll = $vp.ViseCoreDll }
    } finally {
        if (Test-Path -LiteralPath $tmpDir -PathType Container) {
            Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Get-InstalledViseMods([string]$RootDir) {
    $vp = Get-ViperPaths $RootDir
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $vp.ViseDir -PathType Container)) { return @() }
    $tracked = Read-ViseStoreState $RootDir
    $seenFiles = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)

    foreach ($id in ($tracked.Keys | Sort-Object)) {
        $entry = $tracked[$id]
        $kind = [string]$entry.kind
        $isEn = [bool]$entry.enabled
        $fn = [string]$entry.file
        $out.Add([PSCustomObject]@{
            Id          = $id
            DisplayName = if ($entry.name) { [string]$entry.name } else { $id }
            FileName    = $fn
            Version     = [string]$entry.version
            Kind        = $kind
            Enabled     = $isEn
            Files       = @($entry.files)
            Tracked     = $true
        })
        if ($fn) { [void]$seenFiles.Add($fn) }
        foreach ($tf in @($entry.files)) {
            if (-not [string]::IsNullOrWhiteSpace([string]$tf)) {
                [void]$seenFiles.Add((Split-Path -Leaf ([string]$tf)))
            }
        }
    }

    # Also detect untracked user .asi / .luau dropped directly into plugins\ or scripts\
    $bundledSkip = @("vise-luau.asi", "vise-vfs.asi", "vise-menu.asi", "vise-mnk.asi", "vise-console.asi", "hello.asi")
    foreach ($scan in @(
        @{ Dir = (Join-Path $vp.ViseDir "plugins"); Ext = ".asi"; Kind = "VISE .asi"; En = $true },
        @{ Dir = (Join-Path $vp.ViseDir "plugins\.disabled"); Ext = ".asi"; Kind = "VISE .asi"; En = $false },
        @{ Dir = (Join-Path $vp.ViseDir "scripts"); Ext = ".luau"; Kind = "VISE .luau"; En = $true },
        @{ Dir = (Join-Path $vp.ViseDir "scripts\.disabled"); Ext = ".luau"; Kind = "VISE .luau"; En = $false }
    )) {
        if (-not (Test-Path -LiteralPath $scan.Dir -PathType Container)) { continue }
        foreach ($fi in (Get-ChildItem -LiteralPath $scan.Dir -File -ErrorAction SilentlyContinue | Sort-Object Name)) {
            if ($fi.Extension -ine $scan.Ext) { continue }
            if ($bundledSkip -contains $fi.Name.ToLowerInvariant()) { continue }
            if (-not $seenFiles.Add($fi.Name)) { continue }
            $out.Add([PSCustomObject]@{
                Id          = $fi.Name
                DisplayName = [System.IO.Path]::GetFileNameWithoutExtension($fi.Name)
                FileName    = $fi.Name
                Version     = ""
                Kind        = $scan.Kind
                Enabled     = $scan.En
                Files       = @()
                Tracked     = $false
            })
        }
    }
    return $out.ToArray()
}

function Set-ViseModEnabled([string]$RootDir, [string]$ModId, [bool]$Enabled) {
    $vp = Get-ViperPaths $RootDir
    $tracked = Read-ViseStoreState $RootDir
    if ($tracked.ContainsKey($ModId)) {
        $entry = $tracked[$ModId]
        $kind = [string]$entry.kind
        if ($kind -eq "zip") {
            $onDir = Join-Path $vp.ViseDir ("mods\" + $ModId)
            $offDir = Join-Path $vp.ViseDir (".disabled-vfs\" + $ModId)
            if ($Enabled -and (Test-Path -LiteralPath $offDir -PathType Container)) {
                New-Item -ItemType Directory -Path (Split-Path -Parent $onDir) -Force | Out-Null
                if (Test-Path -LiteralPath $onDir) { Remove-Item -LiteralPath $onDir -Recurse -Force }
                Move-Item -LiteralPath $offDir -Destination $onDir -Force
            } elseif (-not $Enabled -and (Test-Path -LiteralPath $onDir -PathType Container)) {
                New-Item -ItemType Directory -Path (Split-Path -Parent $offDir) -Force | Out-Null
                if (Test-Path -LiteralPath $offDir) { Remove-Item -LiteralPath $offDir -Recurse -Force }
                Move-Item -LiteralPath $onDir -Destination $offDir -Force
            }
            # Also toggle any companion .asi / .luau files unpacked from this VFS zip
            foreach ($rel in @($entry.files)) {
                $rNorm = ([string]$rel).Replace('/', '\')
                if ($rNorm -match '^(plugins|scripts)\\([^\\]+)$') {
                    $subF = $Matches[1]; $leafF = $Matches[2]
                    $fOn = Join-Path $vp.ViseDir ("$subF\$leafF")
                    $fOffDir = Join-Path $vp.ViseDir ("$subF\.disabled")
                    $fOff = Join-Path $fOffDir $leafF
                    New-Item -ItemType Directory -Path (Join-Path $vp.ViseDir $subF), $fOffDir -Force | Out-Null
                    if ($Enabled -and (Test-Path -LiteralPath $fOff -PathType Leaf)) {
                        if (Test-Path -LiteralPath $fOn -PathType Leaf) { Remove-Item -LiteralPath $fOn -Force }
                        Move-Item -LiteralPath $fOff -Destination $fOn -Force
                    } elseif (-not $Enabled -and (Test-Path -LiteralPath $fOn -PathType Leaf)) {
                        if (Test-Path -LiteralPath $fOff -PathType Leaf) { Remove-Item -LiteralPath $fOff -Force }
                        Move-Item -LiteralPath $fOn -Destination $fOff -Force
                    }
                }
            }
        } else {
            $sub = if ($kind -eq "luau") { "scripts" } else { "plugins" }
            $fn = [string]$entry.file
            $onPath = Join-Path $vp.ViseDir ("$sub\$fn")
            $offDir = Join-Path $vp.ViseDir ("$sub\.disabled")
            $offPath = Join-Path $offDir $fn
            New-Item -ItemType Directory -Path (Join-Path $vp.ViseDir $sub), $offDir -Force | Out-Null
            if ($Enabled -and (Test-Path -LiteralPath $offPath -PathType Leaf)) {
                if (Test-Path -LiteralPath $onPath -PathType Leaf) { Remove-Item -LiteralPath $onPath -Force }
                Move-Item -LiteralPath $offPath -Destination $onPath -Force
            } elseif (-not $Enabled -and (Test-Path -LiteralPath $onPath -PathType Leaf)) {
                if (Test-Path -LiteralPath $offPath -PathType Leaf) { Remove-Item -LiteralPath $offPath -Force }
                Move-Item -LiteralPath $onPath -Destination $offPath -Force
            }
        }
        $entry.enabled = [bool]$Enabled
        Save-ViseStoreState -RootDir $RootDir -Map $tracked
    } else {
        # Untracked .asi or .luau by filename
        if (Test-BcUnsafeFileName $ModId) { throw "Invalid VISE mod filename: $ModId" }
        $sub = if ($ModId.EndsWith(".luau", [System.StringComparison]::OrdinalIgnoreCase)) { "scripts" } else { "plugins" }
        $onPath = Join-Path $vp.ViseDir ("$sub\$ModId")
        $offDir = Join-Path $vp.ViseDir ("$sub\.disabled")
        $offPath = Join-Path $offDir $ModId
        New-Item -ItemType Directory -Path (Join-Path $vp.ViseDir $sub), $offDir -Force | Out-Null
        if ($Enabled -and (Test-Path -LiteralPath $offPath -PathType Leaf)) {
            Move-Item -LiteralPath $offPath -Destination $onPath -Force
        } elseif (-not $Enabled -and (Test-Path -LiteralPath $onPath -PathType Leaf)) {
            Move-Item -LiteralPath $onPath -Destination $offPath -Force
        }
    }
    [void](Update-ViseBootMarker $RootDir)
}

function Remove-ViseMod([string]$RootDir, [string]$ModId) {
    $vp = Get-ViperPaths $RootDir
    $tracked = Read-ViseStoreState $RootDir
    if ($tracked.ContainsKey($ModId)) {
        $entry = $tracked[$ModId]
        $kind = [string]$entry.kind
        if ($kind -eq "zip") {
            foreach ($d in @((Join-Path $vp.ViseDir ("mods\" + $ModId)), (Join-Path $vp.ViseDir (".disabled-vfs\" + $ModId)))) {
                if (Test-Path -LiteralPath $d -PathType Container) { Remove-Item -LiteralPath $d -Recurse -Force }
            }
            foreach ($rel in @($entry.files)) {
                $p = Join-Path $vp.ViseDir $rel
                if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
            }
        } else {
            $sub = if ($kind -eq "luau") { "scripts" } else { "plugins" }
            $fn = [string]$entry.file
            foreach ($p in @((Join-Path $vp.ViseDir ("$sub\$fn")), (Join-Path $vp.ViseDir ("$sub\.disabled\$fn")))) {
                if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
            }
        }
        $tracked.Remove($ModId)
        Save-ViseStoreState -RootDir $RootDir -Map $tracked
    } else {
        if (Test-BcUnsafeFileName $ModId) { throw "Invalid VISE mod filename: $ModId" }
        $sub = if ($ModId.EndsWith(".luau", [System.StringComparison]::OrdinalIgnoreCase)) { "scripts" } else { "plugins" }
        foreach ($p in @((Join-Path $vp.ViseDir ("$sub\$ModId")), (Join-Path $vp.ViseDir ("$sub\.disabled\$ModId")))) {
            if (Test-Path -LiteralPath $p -PathType Leaf) { Remove-Item -LiteralPath $p -Force }
        }
    }
    [void](Update-ViseBootMarker $RootDir)
}

function Install-ViperStoreMod {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BinDir,
        [Parameter(Mandatory = $true)][object]$ModEntry,
        [scriptblock]$OnProgress = $null
    )
    $vp = Get-ViperPaths $RootDir
    $cfg = Get-ViperKeyConfig $BinDir
    if ([string]::IsNullOrWhiteSpace($ModEntry.file) -or (Test-BcUnsafeFileName $ModEntry.file)) {
        throw "Store entry has invalid filename: '$($ModEntry.file)'"
    }
    if ([string]::IsNullOrWhiteSpace($ModEntry.url) -or -not $ModEntry.url.StartsWith("https://", [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Store entry URL must be HTTPS: '$($ModEntry.url)'"
    }
    if ([string]::IsNullOrWhiteSpace($ModEntry.sha256) -or $ModEntry.sha256.Length -ne 64) {
        throw "Store entry missing valid SHA-256 hash."
    }

    Ensure-ViperSafeDefaults $RootDir
    New-Item -ItemType Directory -Path $vp.DownloadsDir -Force | Out-Null

    $isVise = ($ModEntry.framework -eq "vise")
    if (-not $isVise) {
        if ([int]$ModEntry.abi -ne [int]$cfg.requiredAbi) {
            throw "Mod '$($ModEntry.name)' targets ABI $($ModEntry.abi) (this VIper requires ABI $($cfg.requiredAbi))."
        }
        $tmpDst = Join-Path $vp.DownloadsDir ("stage-" + $ModEntry.file)
        if ($OnProgress) { & $OnProgress ("Downloading $($ModEntry.name) v$($ModEntry.version)...") 20 }
        try {
            $dl = Invoke-BcHttpsStreamDownload `
                -Url $ModEntry.url `
                -DestPath $tmpDst `
                -DownloadsDir $vp.DownloadsDir `
                -ExpectedSha256 $ModEntry.sha256 `
                -ExpectedSize ([int64]$ModEntry.size) `
                -MaxBytes 67108864

            if ($OnProgress) { & $OnProgress ("Verifying PE invariants for $($ModEntry.file)...") 80 }
            $bytes = [System.IO.File]::ReadAllBytes($tmpDst)
            Ensure-BcModTools
            $pe = [BcModTools]::InspectPe($bytes)
            if (-not $pe.IsValidPe -or -not $pe.IsX64 -or $pe.EntryPointRva -ne 0 -or $pe.HasImports -or $pe.HasTls -or -not $pe.HasViperLink) {
                throw "Downloaded mod '$($ModEntry.file)' failed strict VIper PE checks (x64=$($pe.IsX64), ep=$($pe.EntryPointRva), imports=$($pe.HasImports), tls=$($pe.HasTls), VIPER_LINK=$($pe.HasViperLink))."
            }

            $finalPath = Join-Path $vp.ViperModsDir $ModEntry.file
            $disPath = Join-Path $vp.ViperModsDir ($ModEntry.file + ".disabled")
            # Backup existing copy for rollback before replacing
            if (Test-Path -LiteralPath $finalPath -PathType Leaf) {
                $bakDir = Join-Path $vp.ViperModsDir ".backups"
                New-Item -ItemType Directory -Path $bakDir -Force | Out-Null
                $bakName = $ModEntry.file + "." + (Get-Date -Format "yyyyMMdd-HHmmss") + ".bak"
                Copy-Item -LiteralPath $finalPath -Destination (Join-Path $bakDir $bakName) -Force -ErrorAction SilentlyContinue
                $oldBaks = @(Get-ChildItem -LiteralPath $bakDir -Filter ($ModEntry.file + ".*.bak") -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
                if ($oldBaks.Count -gt 2) { $oldBaks | Select-Object -Skip 2 | Remove-Item -Force -ErrorAction SilentlyContinue }
                Remove-Item -LiteralPath $finalPath -Force
            }
            if (Test-Path -LiteralPath $disPath -PathType Leaf) {
                Remove-Item -LiteralPath $disPath -Force -ErrorAction SilentlyContinue
            }
            Move-Item -LiteralPath $tmpDst -Destination $finalPath -Force

            $stLocal = Read-ViperStoreLocalState $RootDir
            $stLocal.installed[$ModEntry.id] = [PSCustomObject]@{
                file    = $ModEntry.file
                version = $ModEntry.version
                sha256  = $dl.Sha256
            }
            Save-ViperStoreLocalState -RootDir $RootDir -State $stLocal
            if ($OnProgress) { & $OnProgress ("Installed $($ModEntry.name) v$($ModEntry.version).") 100 }
            return [PSCustomObject]@{ Ok = $true; Framework = "viper"; Path = $finalPath }
        } catch {
            if (Test-Path -LiteralPath $tmpDst -PathType Leaf) { Remove-Item -LiteralPath $tmpDst -Force -ErrorAction SilentlyContinue }
            throw
        }
    } else {
        # VISE mod (.asi, .luau, or .zip VFS)
        if (-not (Test-Path -LiteralPath $vp.ViseCoreDll -PathType Leaf)) {
            [void](Install-ViseRuntime -RootDir $RootDir -BinDir $BinDir -OnProgress $OnProgress)
        }
        $ext = [System.IO.Path]::GetExtension($ModEntry.file).ToLowerInvariant()
        $tmpDst = Join-Path $vp.DownloadsDir ("stage-vise-" + $ModEntry.file)
        if ($OnProgress) { & $OnProgress ("Downloading VISE mod $($ModEntry.name) v$($ModEntry.version)...") 40 }
        try {
            $dl = Invoke-BcHttpsStreamDownload `
                -Url $ModEntry.url `
                -DestPath $tmpDst `
                -DownloadsDir $vp.DownloadsDir `
                -ExpectedSha256 $ModEntry.sha256 `
                -ExpectedSize ([int64]$ModEntry.size) `
                -MaxBytes 134217728

            $tracked = Read-ViseStoreState $RootDir
            $trackedFiles = New-Object System.Collections.Generic.List[string]
            $kindTag = "asi"
            if ($ext -eq ".asi") {
                $kindTag = "asi"
                $pDir = Join-Path $vp.ViseDir "plugins"
                New-Item -ItemType Directory -Path $pDir -Force | Out-Null
                $dst = Join-Path $pDir $ModEntry.file
                if (Test-Path -LiteralPath $dst -PathType Leaf) { Remove-Item -LiteralPath $dst -Force }
                Move-Item -LiteralPath $tmpDst -Destination $dst -Force
                $trackedFiles.Add("plugins\$($ModEntry.file)")
            } elseif ($ext -eq ".luau") {
                $kindTag = "luau"
                $sDir = Join-Path $vp.ViseDir "scripts"
                New-Item -ItemType Directory -Path $sDir -Force | Out-Null
                $dst = Join-Path $sDir $ModEntry.file
                if (Test-Path -LiteralPath $dst -PathType Leaf) { Remove-Item -LiteralPath $dst -Force }
                Move-Item -LiteralPath $tmpDst -Destination $dst -Force
                $trackedFiles.Add("scripts\$($ModEntry.file)")
            } elseif ($ext -eq ".zip") {
                $kindTag = "zip"
                $extTmp = Join-Path (Get-BcModsTempRoot $RootDir) ("bc-vmod-" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
                try {
                    [void](Expand-BcSafeZip -ZipPath $tmpDst -DestDir $extTmp -MaxTotalBytes 268435456 -MaxFiles 4096)
                    $modRoot = Join-Path $vp.ViseDir ("mods\" + $ModEntry.id)
                    if (Test-Path -LiteralPath $modRoot) { Remove-Item -LiteralPath $modRoot -Recurse -Force }
                    New-Item -ItemType Directory -Path $modRoot -Force | Out-Null
                    $top = @(Get-ChildItem -LiteralPath $extTmp -Force | Where-Object { $_.Name -ne "__MACOSX" })
                    $srcRoot = if ($top.Count -eq 1 -and $top[0].PSIsContainer) { $top[0].FullName } else { $extTmp }
                    foreach ($f in (Get-ChildItem -LiteralPath $srcRoot -Recurse -File)) {
                        $rel = $f.FullName.Substring($srcRoot.Length + 1)
                        if ($f.Extension -ieq ".asi") {
                            $pDir = Join-Path $vp.ViseDir "plugins"
                            New-Item -ItemType Directory -Path $pDir -Force | Out-Null
                            Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $pDir $f.Name) -Force
                            $trackedFiles.Add("plugins\$($f.Name)")
                        } elseif ($f.Extension -ieq ".luau") {
                            $sDir = Join-Path $vp.ViseDir "scripts"
                            New-Item -ItemType Directory -Path $sDir -Force | Out-Null
                            Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $sDir $f.Name) -Force
                            $trackedFiles.Add("scripts\$($f.Name)")
                        } else {
                            $dst = Join-Path $modRoot $rel
                            $dp = Split-Path -Parent $dst
                            if ($dp -and -not (Test-Path -LiteralPath $dp -PathType Container)) { New-Item -ItemType Directory -Path $dp -Force | Out-Null }
                            Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
                        }
                    }
                } finally {
                    if (Test-Path -LiteralPath $extTmp) { Remove-Item -LiteralPath $extTmp -Recurse -Force -ErrorAction SilentlyContinue }
                    if (Test-Path -LiteralPath $tmpDst) { Remove-Item -LiteralPath $tmpDst -Force -ErrorAction SilentlyContinue }
                }
            } else {
                throw "Unsupported VISE mod extension '$ext'."
            }

            $tracked[$ModEntry.id] = [PSCustomObject]@{
                id      = $ModEntry.id
                name    = $ModEntry.name
                file    = $ModEntry.file
                version = $ModEntry.version
                sha256  = $dl.Sha256
                kind    = $kindTag
                enabled = $true
                files   = $trackedFiles.ToArray()
            }
            Save-ViseStoreState -RootDir $RootDir -Map $tracked
            [void](Update-ViseBootMarker $RootDir)
            if ($OnProgress) { & $OnProgress ("Installed VISE mod $($ModEntry.name) v$($ModEntry.version).") 100 }
            return [PSCustomObject]@{ Ok = $true; Framework = "vise"; Path = $vp.ViseDir }
        } catch {
            if (Test-Path -LiteralPath $tmpDst -PathType Leaf) { Remove-Item -LiteralPath $tmpDst -Force -ErrorAction SilentlyContinue }
            throw
        }
    }
}

# ==============================================================================
# PHASE L4: CONTAINED OPT-IN VIPER MOD MANAGER (.\viper\manager\)
# ==============================================================================

function Parse-ViperUpdateToml([string]$TomlText) {
    $res = [PSCustomObject]@{
        kind    = ""
        format  = 0
        expires = [int64]0
        version = ""
        abi     = 0
        notes   = ""
        files   = New-Object System.Collections.Generic.List[object]
    }
    $inFile = $false
    $curF = $null
    foreach ($raw in ($TomlText -split "`r?`n")) {
        $ln = $raw.Trim()
        if ([string]::IsNullOrWhiteSpace($ln) -or $ln.StartsWith("#")) { continue }
        if ($ln -eq "[[file]]") {
            $inFile = $true
            $curF = [PSCustomObject]@{ path = ""; url = ""; sha256 = ""; size = [int64]0 }
            $res.files.Add($curF)
            continue
        }
        if ($ln.StartsWith("[")) { $inFile = $false; $curF = $null; continue }
        $eq = $ln.IndexOf('=')
        if ($eq -le 0) { continue }
        $k = $ln.Substring(0, $eq).Trim()
        $rhs = $ln.Substring($eq + 1).Trim()
        if (-not $rhs.StartsWith('"') -and -not $rhs.StartsWith('[')) {
            $ci = $rhs.IndexOf('#')
            if ($ci -ge 0) { $rhs = $rhs.Substring(0, $ci).Trim() }
        }
        $v = Parse-ViperTomlValue $rhs
        if (-not $inFile) {
            switch ($k) {
                "kind"    { $res.kind = [string]$v }
                "format"  { $res.format = [int]$v }
                "expires" { $res.expires = [int64]$v }
                "version" { $res.version = [string]$v }
                "abi"     { $res.abi = [int]$v }
                "notes"   { $res.notes = [string]$v }
            }
        } elseif ($curF) {
            switch ($k) {
                "path"   { $curF.path = [string]$v }
                "url"    { $curF.url = [string]$v }
                "sha256" { $curF.sha256 = ([string]$v).ToLowerInvariant() }
                "size"   { $curF.size = [int64]$v }
            }
        }
    }
    return $res
}

function Ensure-ContainedViperManagerConfig {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [bool]$AllowTelemetry = $false,
        [switch]$SyncIfExists
    )
    $vp = Get-ViperPaths $RootDir
    New-Item -ItemType Directory -Path $vp.ManagerDir -Force | Out-Null
    $upFlag = if ($AllowTelemetry) { "true" } else { "false" }
    if (-not (Test-Path -LiteralPath $vp.ManagerStateFile -PathType Leaf)) {
        $cfgText = @(
            "# Contained ButterCream Launcher defaults for VIper Mod Manager"
            "# Prevents writing LARP_DATA_DIR into HKCU\Environment and keeps ButterCream F10 free."
            "share_saves = false"
            "upload_logs = $upFlag"
            'overlay_hotkey = "none"'
            ""
        ) -join "`r`n"
        Write-BcModFileAtomic -Path $vp.ManagerStateFile -Content $cfgText
    } elseif ($SyncIfExists) {
        try {
            $lines = [System.Collections.Generic.List[string]]@(Get-Content -LiteralPath $vp.ManagerStateFile -ErrorAction Stop)
            $setShare = $false; $setUp = $false
            for ($i = 0; $i -lt $lines.Count; $i++) {
                if ($lines[$i] -match '^\s*share_saves\s*=') { $lines[$i] = "share_saves = false"; $setShare = $true }
                elseif ($lines[$i] -match '^\s*upload_logs\s*=') { $lines[$i] = "upload_logs = $upFlag"; $setUp = $true }
            }
            if (-not $setShare) { $lines.Add("share_saves = false") }
            if (-not $setUp) { $lines.Add("upload_logs = $upFlag") }
            Write-BcModFileAtomic -Path $vp.ManagerStateFile -Content (($lines -join "`r`n") + "`r`n")
        } catch {}
    }
    Ensure-ViperSafeDefaults $RootDir
    return $vp.ManagerStateFile
}

function Set-ViperOverlayHostEnabled([string]$RootDir, [string]$BinDir, [bool]$Enabled) {
    $vp = Get-ViperPaths $RootDir
    $st = Read-ViperStateFile $RootDir
    if ($Enabled -and -not (Test-Path -LiteralPath $vp.ManagerExe -PathType Leaf)) {
        throw "Install the optional Contained VIper Mod Manager first before enabling the Ctrl+R overlay host."
    }
    $st.allowOverlayHost = [bool]$Enabled
    Save-ViperStateFile -RootDir $RootDir -State $st
    if ($Enabled) {
        [void](Ensure-ContainedViperManagerConfig -RootDir $RootDir -AllowTelemetry ([bool]$st.allowTelemetry) -SyncIfExists)
        Write-BcModFileAtomic -Path $vp.ManagerPtrFile -Content ($vp.ManagerExe + "`r`n")
    } elseif (Test-Path -LiteralPath $vp.ManagerPtrFile -PathType Leaf) {
        Remove-Item -LiteralPath $vp.ManagerPtrFile -Force -ErrorAction SilentlyContinue
    }
    return (Get-ViperFrameworkStatus -RootDir $RootDir -BinDir $BinDir)
}

function Install-ContainedViperManager {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BinDir,
        [scriptblock]$OnProgress = $null
    )
    $vp = Get-ViperPaths $RootDir
    $cfg = Get-ViperKeyConfig $BinDir
    New-Item -ItemType Directory -Path $vp.ManagerDir, $vp.DownloadsDir -Force | Out-Null

    if ($OnProgress) { & $OnProgress "Fetching Ed25519-signed VIper Mod Manager manifest..." 10 }
    $manifestUrls = @(
        "https://github.com/$($cfg.managerRepo)/releases/latest/download",
        "https://github.com/$($cfg.frameworkRepo)/releases/latest/download",
        ($cfg.mirrorBaseUrl.TrimEnd('/') + "/releases/latest")
    )
    $mf = $null
    $lastErr = ""
    foreach ($base in $manifestUrls) {
        try {
            $doc = Invoke-BcHttpsGetBytes -Url ($base + "/update-v1.toml") -MaxBytes 1048576
            $sig = [System.Text.Encoding]::UTF8.GetString((Invoke-BcHttpsGetBytes -Url ($base + "/update-v1.toml.sig") -MaxBytes 4096))
            $verif = Test-ViperSignedDoc -DocBytes $doc -SigText $sig -PublicKeys $cfg.releaseKeys
            if (-not $verif.Valid) { $lastErr = "$base`: $($verif.Error)"; continue }
            $parsed = Parse-ViperUpdateToml ([System.Text.Encoding]::UTF8.GetString($doc))
            $nowUnix = [int64][Math]::Floor(([DateTimeOffset]::UtcNow).ToUnixTimeSeconds())
            if ($parsed.kind -ne "viper-update" -or $parsed.format -ne 1 -or $nowUnix -gt $parsed.expires) {
                $lastErr = "$base`: invalid or expired update-v1.toml."
                continue
            }
            $mf = $parsed
            break
        } catch {
            $lastErr = "$base`: $($_.Exception.Message)"
        }
    }
    if (-not $mf) {
        throw "Could not verify signed update-v1.toml for VIper Mod Manager: $lastErr"
    }

    $exeEntry = $mf.files | Where-Object { $_.path -ieq "viper-mod-manager.exe" } | Select-Object -First 1
    if (-not $exeEntry) { $exeEntry = $mf.files | Where-Object { $_.path -ieq "viper.exe" } | Select-Object -First 1 }
    if (-not $exeEntry -or [string]::IsNullOrWhiteSpace($exeEntry.sha256)) {
        throw "Signed update-v1.toml did not list viper-mod-manager.exe with a SHA-256 checksum."
    }

    $dlUrls = @(
        "https://github.com/$($cfg.managerRepo)/releases/download/v$($mf.version)/viper-mod-manager.exe",
        $exeEntry.url
    ) | Select-Object -Unique

    $dlOk = $false
    $dlErr = ""
    foreach ($u in $dlUrls) {
        if ([string]::IsNullOrWhiteSpace($u) -or -not $u.StartsWith("https://", [System.StringComparison]::OrdinalIgnoreCase)) { continue }
        try {
            if ($OnProgress) { & $OnProgress ("Downloading viper-mod-manager.exe v$($mf.version) (~$([math]::Round($exeEntry.size / 1MB, 1)) MB)...") 35 }
            [void](Invoke-BcHttpsStreamDownload `
                -Url $u `
                -DestPath $vp.ManagerExe `
                -DownloadsDir $vp.DownloadsDir `
                -ExpectedSha256 $exeEntry.sha256 `
                -ExpectedSize ([int64]$exeEntry.size) `
                -MaxBytes 67108864)
            $dlOk = $true
            break
        } catch {
            $dlErr = $_.Exception.Message
        }
    }
    if (-not $dlOk) {
        throw "Failed to download & verify viper-mod-manager.exe: $dlErr"
    }

    if ($OnProgress) { & $OnProgress "Applying portable containment defaults (share_saves=false, F10 free)..." 92 }
    $st = Read-ViperStateFile $RootDir
    [void](Ensure-ContainedViperManagerConfig -RootDir $RootDir -AllowTelemetry ([bool]$st.allowTelemetry) -SyncIfExists)
    Write-BcModFileAtomic -Path (Join-Path $vp.ManagerDir ".version.txt") -Content ($mf.version + "`r`n")
    if ($OnProgress) { & $OnProgress ("Contained VIper Mod Manager v$($mf.version) ready.") 100 }
    return [PSCustomObject]@{ Ok = $true; Version = $mf.version; ExePath = $vp.ManagerExe }
}

function Set-ViperStoreConsentSeen([string]$RootDir) {
    $st = Read-ViperStateFile $RootDir
    $st.storeConsentSeen = $true
    Save-ViperStateFile -RootDir $RootDir -State $st
}

function Start-ContainedViperManager([string]$RootDir, [string]$BinDir) {
    $vp = Get-ViperPaths $RootDir
    if (-not (Test-Path -LiteralPath $vp.ManagerExe -PathType Leaf)) {
        throw "Contained VIper Mod Manager is not installed."
    }
    $st = Read-ViperStateFile $RootDir
    [void](Ensure-ContainedViperManagerConfig -RootDir $RootDir -AllowTelemetry ([bool]$st.allowTelemetry) -SyncIfExists)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $vp.ManagerExe
    $psi.WorkingDirectory = $vp.ManagerDir
    $psi.UseShellExecute = $false
    $psi.EnvironmentVariables["VIPER_HOME"] = $vp.ViperHome
    if (-not $st.allowTelemetry) {
        $psi.EnvironmentVariables["VIPER_OFFLINE"] = "1"
    } elseif ($psi.EnvironmentVariables.ContainsKey("VIPER_OFFLINE")) {
        $psi.EnvironmentVariables.Remove("VIPER_OFFLINE")
    }
    return [System.Diagnostics.Process]::Start($psi)
}

function Remove-ContainedViperManager([string]$RootDir, [string]$BinDir) {
    $vp = Get-ViperPaths $RootDir
    if (Test-Path -LiteralPath $vp.ManagerPtrFile -PathType Leaf) {
        Remove-Item -LiteralPath $vp.ManagerPtrFile -Force -ErrorAction SilentlyContinue
    }
    if (Test-Path -LiteralPath $vp.ManagerDir -PathType Container) {
        Remove-Item -LiteralPath $vp.ManagerDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    $st = Read-ViperStateFile $RootDir
    $st.allowOverlayHost = $false
    Save-ViperStateFile -RootDir $RootDir -State $st
    return (Get-ViperFrameworkStatus -RootDir $RootDir -BinDir $BinDir)
}

# ==============================================================================
# Atomic Mod Profiles & Opt-In Custom Release URL Checker (Q-2.1)
# ==============================================================================
function Get-ModProfilesPath([string]$RootDir) {
    return (Join-Path $RootDir "mods\bc-mod-profiles.json")
}

function Get-ModProfiles([string]$RootDir) {
    $path = Get-ModProfilesPath $RootDir
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return @() }
    try {
        $raw = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
        $obj = $raw | ConvertFrom-Json
        if ($obj -and $obj.profiles) { return @($obj.profiles) }
    } catch {}
    return @()
}

function Write-ModProfilesStore([string]$RootDir, [object[]]$Profiles) {
    $path = Get-ModProfilesPath $RootDir
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    $payload = [PSCustomObject]@{
        schemaVersion = 1
        updatedAtUtc  = [DateTime]::UtcNow.ToString("o")
        profiles      = @($Profiles)
    }
    $json = $payload | ConvertTo-Json -Depth 8
    $tmp = $path + ".tmp-" + [Guid]::NewGuid().ToString("N").Substring(0, 8)
    try {
        [System.IO.File]::WriteAllText($tmp, ($json + "`r`n"), $utf8NoBom)
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            Move-Item -LiteralPath $tmp -Destination $path -Force -ErrorAction Stop
        } else {
            Move-Item -LiteralPath $tmp -Destination $path -ErrorAction Stop
        }
    } catch {
        if (Test-Path -LiteralPath $tmp -PathType Leaf) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }
        throw
    }
    return $path
}

function Get-CurrentModProfileSnapshot([string]$RootDir, [string]$BinDir) {
    $native = @(Get-InstalledNativeMods -RootDir $RootDir -BinDir $BinDir)
    $nativeEnabled = @($native | Where-Object { $_.Enabled } | ForEach-Object { [string]$_.FileName })
    $nativeDisabled = @($native | Where-Object { -not $_.Enabled } | ForEach-Object { [string]$_.FileName })
    $order = @(Read-NativeLoadOrder $RootDir)
    $vpState = Read-ViperStateFile $RootDir
    $viperMods = @(Get-InstalledViperMods $RootDir | Where-Object { -not $_.IsFramework })
    $viperEnabled = @($viperMods | Where-Object { $_.Enabled } | ForEach-Object { [string]$_.FileName })
    $viperDisabled = @($viperMods | Where-Object { -not $_.Enabled } | ForEach-Object { [string]$_.FileName })
    return [PSCustomObject]@{
        viperEnabled   = [bool]$vpState.enabled
        nativeOrder    = $order
        nativeEnabled  = $nativeEnabled
        nativeDisabled = $nativeDisabled
        viperEnabledMods  = $viperEnabled
        viperDisabledMods = $viperDisabled
    }
}

function Save-ModProfile([string]$RootDir, [string]$BinDir, [string]$Name, [hashtable]$CustomUpdateUrls = $null) {
    $clean = ([string]$Name).Trim()
    if ([string]::IsNullOrWhiteSpace($clean) -or $clean.Length -gt 64) {
        throw "Mod profile name must be 1-64 characters."
    }
    $snap = Get-CurrentModProfileSnapshot -RootDir $RootDir -BinDir $BinDir
    $urlMap = [ordered]@{}
    if ($CustomUpdateUrls) {
        foreach ($k in $CustomUpdateUrls.Keys) {
            $u = ([string]$CustomUpdateUrls[$k]).Trim()
            if (-not [string]::IsNullOrWhiteSpace($u)) {
                $chk = Test-CustomModUpdateUrl -Url $u
                if (-not $chk.Valid) { throw "Rejected custom mod update URL for '$k': $($chk.Error)" }
                $urlMap[[string]$k] = $chk.NormalizedUrl
            }
        }
    }
    $entry = [PSCustomObject]@{
        name             = $clean
        savedAtUtc       = [DateTime]::UtcNow.ToString("o")
        snapshot         = $snap
        customUpdateUrls = [PSCustomObject]$urlMap
    }
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($p in @(Get-ModProfiles $RootDir)) {
        if (-not ([string]$p.name).Equals($clean, [System.StringComparison]::OrdinalIgnoreCase)) {
            $list.Add($p)
        }
    }
    $list.Add($entry)
    [void](Write-ModProfilesStore -RootDir $RootDir -Profiles $list.ToArray())
    return $entry
}

function Remove-ModProfile([string]$RootDir, [string]$Name) {
    $clean = ([string]$Name).Trim()
    $kept = @(Get-ModProfiles $RootDir | Where-Object { -not ([string]$_.name).Equals($clean, [System.StringComparison]::OrdinalIgnoreCase) })
    $origCount = @(Get-ModProfiles $RootDir).Count
    [void](Write-ModProfilesStore -RootDir $RootDir -Profiles $kept)
    return ($kept.Count -lt $origCount)
}

function Apply-ModProfile([string]$RootDir, [string]$BinDir, [string]$Name, [switch]$FailAfterFirstStepForTest) {
    $clean = ([string]$Name).Trim()
    $target = @(Get-ModProfiles $RootDir | Where-Object { ([string]$_.name).Equals($clean, [System.StringComparison]::OrdinalIgnoreCase) }) | Select-Object -First 1
    if (-not $target -or -not $target.snapshot) {
        return [PSCustomObject]@{ Ok = $false; RolledBack = $false; Error = "Mod profile '$clean' not found." }
    }
    $prevSnap = Get-CurrentModProfileSnapshot -RootDir $RootDir -BinDir $BinDir
    $tSnap = $target.snapshot
    $restoreSnap = {
        param($Snap)
        foreach ($fn in @($Snap.nativeEnabled)) {
            if ($fn) { try { Set-NativeModEnabled -RootDir $RootDir -FileName $fn -Enabled $true } catch {} }
        }
        foreach ($fn in @($Snap.nativeDisabled)) {
            if ($fn) { try { Set-NativeModEnabled -RootDir $RootDir -FileName $fn -Enabled $false } catch {} }
        }
        if ($Snap.nativeOrder -and @($Snap.nativeOrder).Count -gt 0) {
            try { Write-NativeLoadOrder -RootDir $RootDir -Order @($Snap.nativeOrder) } catch {}
        }
        foreach ($fn in @($Snap.viperEnabledMods)) {
            if ($fn -and (Get-Command Set-ViperModEnabled -ErrorAction SilentlyContinue)) {
                try { Set-ViperModEnabled -RootDir $RootDir -FileName $fn -Enabled $true } catch {}
            }
        }
        foreach ($fn in @($Snap.viperDisabledMods)) {
            if ($fn -and (Get-Command Set-ViperModEnabled -ErrorAction SilentlyContinue)) {
                try { Set-ViperModEnabled -RootDir $RootDir -FileName $fn -Enabled $false } catch {}
            }
        }
        try {
            $curS = Read-ViperStateFile $RootDir
            $curS.enabled = [bool]$Snap.viperEnabled
            Save-ViperStateFile -RootDir $RootDir -State $curS
        } catch {}
    }

    try {
        foreach ($fn in @($tSnap.nativeEnabled)) {
            if ($fn) { Set-NativeModEnabled -RootDir $RootDir -FileName $fn -Enabled $true }
        }
        if ($FailAfterFirstStepForTest) { throw "Simulated partial profile swap failure" }
        foreach ($fn in @($tSnap.nativeDisabled)) {
            if ($fn) { Set-NativeModEnabled -RootDir $RootDir -FileName $fn -Enabled $false }
        }
        if ($tSnap.nativeOrder -and @($tSnap.nativeOrder).Count -gt 0) {
            Write-NativeLoadOrder -RootDir $RootDir -Order @($tSnap.nativeOrder)
        }
        foreach ($fn in @($tSnap.viperEnabledMods)) {
            if ($fn -and (Get-Command Set-ViperModEnabled -ErrorAction SilentlyContinue)) {
                Set-ViperModEnabled -RootDir $RootDir -FileName $fn -Enabled $true
            }
        }
        foreach ($fn in @($tSnap.viperDisabledMods)) {
            if ($fn -and (Get-Command Set-ViperModEnabled -ErrorAction SilentlyContinue)) {
                Set-ViperModEnabled -RootDir $RootDir -FileName $fn -Enabled $false
            }
        }
        $st = Read-ViperStateFile $RootDir
        $st.enabled = [bool]$tSnap.viperEnabled
        Save-ViperStateFile -RootDir $RootDir -State $st
        return [PSCustomObject]@{ Ok = $true; RolledBack = $false; Profile = $clean; Error = "" }
    } catch {
        $errMsg = $_.Exception.Message
        & $restoreSnap $prevSnap
        return [PSCustomObject]@{ Ok = $false; RolledBack = $true; Profile = $clean; Error = "Apply failed and rolled back cleanly: $errMsg" }
    }
}

function Test-CustomModUpdateUrl([string]$Url) {
    if ([string]::IsNullOrWhiteSpace($Url)) {
        return [PSCustomObject]@{ Valid = $false; Error = "Empty URL"; NormalizedUrl = ""; Host = ""; ApiUrl = "" }
    }
    $trimmed = $Url.Trim()
    $uri = $null
    if (-not [System.Uri]::TryCreate($trimmed, [System.UriKind]::Absolute, [ref]$uri)) {
        return [PSCustomObject]@{ Valid = $false; Error = "Malformed URL"; NormalizedUrl = ""; Host = ""; ApiUrl = "" }
    }
    if ($uri.Scheme -ne "https") {
        return [PSCustomObject]@{ Valid = $false; Error = "Only https:// URLs are allowed"; NormalizedUrl = ""; Host = ""; ApiUrl = "" }
    }
    if (-not [string]::IsNullOrEmpty($uri.UserInfo)) {
        return [PSCustomObject]@{ Valid = $false; Error = "Userinfo in URL is not allowed"; NormalizedUrl = ""; Host = ""; ApiUrl = "" }
    }
    $h = $uri.Host.ToLowerInvariant()
    if ($h -notin @("github.com", "git.gtahub.st", "codeberg.org")) {
        return [PSCustomObject]@{ Valid = $false; Error = "Host '$h' is not allowlisted (use github.com, git.gtahub.st, or codeberg.org)"; NormalizedUrl = ""; Host = $h; ApiUrl = "" }
    }
    $seg = @($uri.AbsolutePath.Trim('/').Split('/') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($seg.Count -lt 2) {
        return [PSCustomObject]@{ Valid = $false; Error = "Expected https://$h/<owner>/<repo>"; NormalizedUrl = ""; Host = $h; ApiUrl = "" }
    }
    $owner = $seg[0]; $repo = ($seg[1] -replace '\.git$', '')
    if ($owner -notmatch '^[A-Za-z0-9._-]+$' -or $repo -notmatch '^[A-Za-z0-9._-]+$') {
        return [PSCustomObject]@{ Valid = $false; Error = "Invalid owner/repo characters"; NormalizedUrl = ""; Host = $h; ApiUrl = "" }
    }
    $apiUrl = if ($h -eq "github.com") {
        "https://api.github.com/repos/$owner/$repo/releases/latest"
    } else {
        "https://$h/api/v1/repos/$owner/$repo/releases/latest"
    }
    return [PSCustomObject]@{
        Valid         = $true
        Error         = ""
        NormalizedUrl = "https://$h/$owner/$repo"
        Host          = $h
        ApiUrl        = $apiUrl
    }
}

function ConvertTo-SafeRemoteLabel([string]$Raw, [int]$MaxLen = 120) {
    if ([string]::IsNullOrEmpty($Raw)) { return "" }
    $clean = [regex]::Replace($Raw, '[\x00-\x1F\x7F]+', ' ').Trim()
    if ($clean.Length -gt $MaxLen) { $clean = $clean.Substring(0, $MaxLen) }
    return $clean
}

function Get-CustomModUpdateInfo {
    param(
        [Parameter(Mandatory = $true)][string]$ReleasePageUrl,
        [string]$CurrentVersion = "",
        [string]$MockJsonText = ""
    )
    $chk = Test-CustomModUpdateUrl -Url $ReleasePageUrl
    if (-not $chk.Valid) {
        return [PSCustomObject]@{ Ok = $false; Error = $chk.Error; UpdateAvailable = $false; LatestTag = ""; HtmlUrl = "" }
    }
    $rawJson = $MockJsonText
    if ([string]::IsNullOrWhiteSpace($rawJson)) {
        try {
            $req = [System.Net.HttpWebRequest]::Create($chk.ApiUrl)
            $req.UserAgent = "ButterCream-Launcher"
            $req.Timeout = 10000
            $req.ReadWriteTimeout = 10000
            $req.AllowAutoRedirect = $true
            $resp = $req.GetResponse()
            try {
                $sr = New-Object System.IO.StreamReader($resp.GetResponseStream(), [System.Text.Encoding]::UTF8)
                try { $rawJson = $sr.ReadToEnd() } finally { $sr.Dispose() }
            } finally {
                $resp.Dispose()
            }
        } catch {
            return [PSCustomObject]@{ Ok = $false; Error = "Lookup failed: $($_.Exception.Message)"; UpdateAvailable = $false; LatestTag = ""; HtmlUrl = $chk.NormalizedUrl }
        }
    }
    # Remote strings are strictly untrusted passive data (never executed)
    try {
        $rel = $rawJson | ConvertFrom-Json
        $tag = ConvertTo-SafeRemoteLabel ([string]$rel.tag_name) 48
        $title = ConvertTo-SafeRemoteLabel ([string]$rel.name) 96
        $html = $chk.NormalizedUrl + "/releases"
        if ($rel.html_url) {
            $hChk = Test-CustomModUpdateUrl -Url ([string]$rel.html_url)
            if ($hChk.Valid) { $html = ([string]$rel.html_url).Trim() }
        }
        $isNewer = $false
        if (-not [string]::IsNullOrWhiteSpace($tag) -and -not [string]::IsNullOrWhiteSpace($CurrentVersion)) {
            $isNewer = ((Compare-BcSemVer $tag $CurrentVersion) -gt 0)
        }
        return [PSCustomObject]@{
            Ok              = $true
            Error           = ""
            LatestTag       = $tag
            ReleaseTitle    = $title
            HtmlUrl         = $html
            UpdateAvailable = $isNewer
        }
    } catch {
        return [PSCustomObject]@{ Ok = $false; Error = "Invalid release JSON"; UpdateAvailable = $false; LatestTag = ""; HtmlUrl = $chk.NormalizedUrl }
    }
}

# ==============================================================================
# Automated VIper Freshness Gate (R-2: runtime warning + pre-release gate)
# ==============================================================================
function Test-ViperFreshnessGate {
    param(
        [Parameter(Mandatory = $true)][string]$RootDir,
        [Parameter(Mandatory = $true)][string]$BinDir,
        [int]$MaxAgeDays = 90
    )
    $st = Get-ViperFrameworkStatus -RootDir $RootDir -BinDir $BinDir
    $warnings = New-Object System.Collections.Generic.List[string]
    $errors = New-Object System.Collections.Generic.List[string]
    $ageDays = -1
    $vp = Get-ViperPaths $RootDir
    if ($st.Installed -and (Test-Path -LiteralPath $vp.CoreDll -PathType Leaf)) {
        try {
            $ageDays = [int][Math]::Floor(([DateTime]::UtcNow - (Get-Item -LiteralPath $vp.CoreDll).LastWriteTimeUtc).TotalDays)
            if ($MaxAgeDays -gt 0 -and $ageDays -gt $MaxAgeDays) {
                $warnings.Add("VIper core DLL is $ageDays day(s) old (threshold: $MaxAgeDays days).")
            }
        } catch {}
    }
    if ($st.HasLegacyPadHost) {
        $errors.Add("Legacy VIper pad_host mod(s) detected: " + ($st.LegacyPadHostMods -join ", "))
    }
    if ($st.Installed -and $st.NeedsCompatEnv) {
        $warnings.Add("VIper v$($st.Version) is older than native compat baseline v$($st.MinNativeCompatVer).")
    }
    if ($st.OrphanViperMods) {
        $warnings.Add("Enabled VIper/VISE mods exist while VIper Framework is disabled.")
    }
    return [PSCustomObject]@{
        Ok               = ($errors.Count -eq 0)
        Installed        = [bool]$st.Installed
        CoreVersion      = [string]$st.Version
        NeedsCompatEnv   = [bool]$st.NeedsCompatEnv
        HasLegacyPadHost = [bool]$st.HasLegacyPadHost
        LegacyMods       = @($st.LegacyPadHostMods)
        AgeDays          = $ageDays
        Warnings         = @($warnings.ToArray())
        Errors           = @($errors.ToArray())
    }
}

