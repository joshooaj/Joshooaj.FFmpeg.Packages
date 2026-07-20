using System;
using System.IO;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using FFmpeg.AutoGen;

internal static class JoshooajFFmpegAutoGenBootstrap
{
    [ModuleInitializer]
    internal static void Initialize()
    {
        var platform = RuntimeInformation.IsOSPlatform(OSPlatform.Windows)
            ? "win"
            : RuntimeInformation.IsOSPlatform(OSPlatform.Linux)
                ? "linux"
                : null;
        var architecture = RuntimeInformation.OSArchitecture == Architecture.X64
            ? "x64"
            : RuntimeInformation.OSArchitecture == Architecture.Arm64
                ? "arm64"
                : null;
        var runtimeIdentifier = platform is null || architecture is null
            ? null
            : $"{platform}-{architecture}";
        var runtimeNativePath = Path.Combine(
            AppContext.BaseDirectory,
            "runtimes",
            runtimeIdentifier ?? string.Empty,
            "native");

        if (Directory.Exists(runtimeNativePath))
        {
            ffmpeg.RootPath = runtimeNativePath;
            return;
        }

        var nativeLibraryName = RuntimeInformation.IsOSPlatform(OSPlatform.Windows)
            ? $"avutil-{ffmpeg.LIBAVUTIL_VERSION_MAJOR}.dll"
            : $"libavutil.so.{ffmpeg.LIBAVUTIL_VERSION_MAJOR}";

        if (File.Exists(Path.Combine(AppContext.BaseDirectory, nativeLibraryName)))
        {
            ffmpeg.RootPath = AppContext.BaseDirectory;
        }
    }
}
