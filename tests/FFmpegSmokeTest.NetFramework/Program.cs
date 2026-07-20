using System;
using System.IO;
using System.Runtime.InteropServices;
using FFmpeg.AutoGen;

internal static unsafe class Program
{
    private static int Main(string[] args)
    {
        if (args.Length != 1 || (args[0] != "LGPL" && args[0] != "GPL"))
        {
            Console.Error.WriteLine("Usage: FFmpegSmokeTest.NetFramework <LGPL|GPL>");
            return 2;
        }

        try
        {
            ValidateRuntime();
            ValidateBootstrapRoot();
            ValidateNativeFiles();
            ValidateLibraries();
            ValidateLicense(args[0]);
            Console.WriteLine($"PASS: FFmpeg {ffmpeg.av_version_info()} loaded from {ffmpeg.RootPath}");
            return 0;
        }
        catch (Exception exception)
        {
            Console.Error.WriteLine($"FAIL: {exception.Message}");
            return 1;
        }
    }

    private static void ValidateRuntime()
    {
        Assert(RuntimeInformation.IsOSPlatform(OSPlatform.Windows), ".NET Framework smoke test requires Windows.");
        Assert(IntPtr.Size == 8, "Process is not x64. Use AnyCPU with Prefer32Bit disabled or PlatformTarget=x64.");
    }

    private static void ValidateBootstrapRoot()
    {
        var baseDirectory = Path.GetFullPath(AppContext.BaseDirectory).TrimEnd(Path.DirectorySeparatorChar);
        var rootPath = Path.GetFullPath(ffmpeg.RootPath).TrimEnd(Path.DirectorySeparatorChar);
        Assert(rootPath == baseDirectory, $"Root path was '{ffmpeg.RootPath}', expected '{AppContext.BaseDirectory}'.");
    }

    private static void ValidateNativeFiles()
    {
        var requiredLibraries = new[]
        {
            $"avutil-{ffmpeg.LIBAVUTIL_VERSION_MAJOR}.dll",
            $"avcodec-{ffmpeg.LIBAVCODEC_VERSION_MAJOR}.dll",
            $"avformat-{ffmpeg.LIBAVFORMAT_VERSION_MAJOR}.dll"
        };

        foreach (var library in requiredLibraries)
        {
            var libraryPath = Path.Combine(ffmpeg.RootPath, library);
            Assert(File.Exists(libraryPath), $"Missing native library '{libraryPath}'.");
        }
    }

    private static void ValidateLibraries()
    {
        AssertVersion("avutil", ffmpeg.avutil_version(), ffmpeg.LIBAVUTIL_VERSION_MAJOR);
        AssertVersion("avcodec", ffmpeg.avcodec_version(), ffmpeg.LIBAVCODEC_VERSION_MAJOR);
        AssertVersion("avformat", ffmpeg.avformat_version(), ffmpeg.LIBAVFORMAT_VERSION_MAJOR);
        Assert(ffmpeg.avformat_network_init() >= 0, "avformat_network_init failed.");
    }

    private static void ValidateLicense(string licenseFamily)
    {
        var licenseName = licenseFamily == "LGPL"
            ? "LICENSE.LGPLv3.txt"
            : "LICENSE.GPLv3.txt";
        var licensePath = Path.Combine(AppContext.BaseDirectory, "licenses", "FFmpeg", licenseName);
        Assert(File.Exists(licensePath), $"Missing output license '{licensePath}'.");
        Assert(new FileInfo(licensePath).Length > 0, $"Output license '{licensePath}' is empty.");
    }

    private static void AssertVersion(string library, uint version, int expectedMajor)
    {
        var actualMajor = (int)(version >> 16);
        Assert(actualMajor == expectedMajor, $"{library} ABI major was {actualMajor}, expected {expectedMajor}.");
    }

    private static void Assert(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
    }
}
