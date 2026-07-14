using System.Runtime.InteropServices;
using FFmpeg.AutoGen;

internal static unsafe class Program
{
    private static int Main(string[] args)
    {
        if (args.Length != 2 || (args[0] != "portable" && args[0] != "publish"))
        {
            Console.Error.WriteLine("Usage: FFmpegSmokeTest <portable|publish> <LGPL|GPL>");
            return 2;
        }

        try
        {
            ValidateBootstrap(args[0]);
            ValidateLibraries();
            DecodeWaveFixture();
            ValidateLicense(args[1]);
            Console.WriteLine($"PASS: FFmpeg {ffmpeg.av_version_info()} loaded from {ffmpeg.RootPath}");
            return 0;
        }
        catch (Exception exception)
        {
            Console.Error.WriteLine($"FAIL: {exception.Message}");
            return 1;
        }
    }

    private static void ValidateBootstrap(string mode)
    {
        var expectedRoot = mode == "portable"
            ? Path.Combine(AppContext.BaseDirectory, "runtimes", GetRuntimeIdentifier(), "native")
            : AppContext.BaseDirectory;

        Assert(
            Path.GetFullPath(ffmpeg.RootPath).TrimEnd(Path.DirectorySeparatorChar) ==
            Path.GetFullPath(expectedRoot).TrimEnd(Path.DirectorySeparatorChar),
            $"Bootstrap root was '{ffmpeg.RootPath}', expected '{expectedRoot}'.");

        var avutilName = OperatingSystem.IsWindows()
            ? $"avutil-{ffmpeg.LIBAVUTIL_VERSION_MAJOR}.dll"
            : $"libavutil.so.{ffmpeg.LIBAVUTIL_VERSION_MAJOR}";
        Assert(File.Exists(Path.Combine(ffmpeg.RootPath, avutilName)), $"Missing bootstrap library '{avutilName}'.");
    }

    private static void ValidateLibraries()
    {
        AssertVersion("avutil", ffmpeg.avutil_version(), ffmpeg.LIBAVUTIL_VERSION_MAJOR);
        AssertVersion("avcodec", ffmpeg.avcodec_version(), ffmpeg.LIBAVCODEC_VERSION_MAJOR);
        AssertVersion("avformat", ffmpeg.avformat_version(), ffmpeg.LIBAVFORMAT_VERSION_MAJOR);
        AssertVersion("avfilter", ffmpeg.avfilter_version(), ffmpeg.LIBAVFILTER_VERSION_MAJOR);
        AssertVersion("avdevice", ffmpeg.avdevice_version(), ffmpeg.LIBAVDEVICE_VERSION_MAJOR);
        AssertVersion("swresample", ffmpeg.swresample_version(), ffmpeg.LIBSWRESAMPLE_VERSION_MAJOR);
        AssertVersion("swscale", ffmpeg.swscale_version(), ffmpeg.LIBSWSCALE_VERSION_MAJOR);
        Assert(ffmpeg.avformat_network_init() >= 0, "avformat_network_init failed.");
    }

    private static void DecodeWaveFixture()
    {
        var fixturePath = Path.Combine(Path.GetTempPath(), $"ffmpeg-bundle-{Guid.NewGuid():N}.wav");
        WriteWaveFixture(fixturePath);

        AVFormatContext* formatContext = null;
        AVCodecContext* codecContext = null;
        AVPacket* packet = null;
        AVFrame* frame = null;

        try
        {
            ThrowIfError(ffmpeg.avformat_open_input(&formatContext, fixturePath, null, null), "avformat_open_input");
            ThrowIfError(ffmpeg.avformat_find_stream_info(formatContext, null), "avformat_find_stream_info");

            AVCodec* decoder = null;
            var streamIndex = ffmpeg.av_find_best_stream(
                formatContext,
                AVMediaType.AVMEDIA_TYPE_AUDIO,
                -1,
                -1,
                &decoder,
                0);
            ThrowIfError(streamIndex, "av_find_best_stream");
            Assert(decoder != null, "av_find_best_stream did not return a decoder.");

            codecContext = ffmpeg.avcodec_alloc_context3(decoder);
            Assert(codecContext != null, "avcodec_alloc_context3 returned null.");
            ThrowIfError(
                ffmpeg.avcodec_parameters_to_context(codecContext, formatContext->streams[streamIndex]->codecpar),
                "avcodec_parameters_to_context");
            ThrowIfError(ffmpeg.avcodec_open2(codecContext, decoder, null), "avcodec_open2");

            packet = ffmpeg.av_packet_alloc();
            frame = ffmpeg.av_frame_alloc();
            Assert(packet != null && frame != null, "Could not allocate packet and frame.");

            var decoded = false;
            while (ffmpeg.av_read_frame(formatContext, packet) >= 0)
            {
                if (packet->stream_index == streamIndex)
                {
                    ThrowIfError(ffmpeg.avcodec_send_packet(codecContext, packet), "avcodec_send_packet");
                    if (ffmpeg.avcodec_receive_frame(codecContext, frame) >= 0)
                    {
                        decoded = frame->nb_samples > 0;
                    }
                }

                ffmpeg.av_packet_unref(packet);
                if (decoded)
                {
                    break;
                }
            }

            Assert(decoded, "FFmpeg did not decode a non-empty audio frame.");
        }
        finally
        {
            if (frame != null)
            {
                ffmpeg.av_frame_free(&frame);
            }
            if (packet != null)
            {
                ffmpeg.av_packet_free(&packet);
            }
            if (codecContext != null)
            {
                ffmpeg.avcodec_free_context(&codecContext);
            }
            if (formatContext != null)
            {
                ffmpeg.avformat_close_input(&formatContext);
            }
            File.Delete(fixturePath);
        }
    }

    private static void ValidateLicense(string licenseFamily)
    {
        var licenseName = licenseFamily.ToUpperInvariant() switch
        {
            "LGPL" => "LICENSE.LGPLv3.txt",
            "GPL" => "LICENSE.GPLv3.txt",
            _ => throw new InvalidOperationException($"Unknown license family '{licenseFamily}'.")
        };
        var licensePath = Path.Combine(AppContext.BaseDirectory, "licenses", "FFmpeg", licenseName);
        Assert(File.Exists(licensePath), $"Missing output license '{licensePath}'.");
        Assert(new FileInfo(licensePath).Length > 0, $"Output license '{licensePath}' is empty.");
    }

    private static void WriteWaveFixture(string path)
    {
        const int sampleRate = 8000;
        const short channels = 1;
        const short bitsPerSample = 16;
        const int sampleCount = 800;
        var dataLength = sampleCount * channels * (bitsPerSample / 8);

        using var stream = File.Create(path);
        using var writer = new BinaryWriter(stream);
        writer.Write("RIFF"u8);
        writer.Write(36 + dataLength);
        writer.Write("WAVEfmt "u8);
        writer.Write(16);
        writer.Write((short)1);
        writer.Write(channels);
        writer.Write(sampleRate);
        writer.Write(sampleRate * channels * (bitsPerSample / 8));
        writer.Write((short)(channels * (bitsPerSample / 8)));
        writer.Write(bitsPerSample);
        writer.Write("data"u8);
        writer.Write(dataLength);

        for (var index = 0; index < sampleCount; index++)
        {
            var sample = (short)(Math.Sin(2 * Math.PI * 440 * index / sampleRate) * short.MaxValue / 4);
            writer.Write(sample);
        }
    }

    private static string GetRuntimeIdentifier()
    {
        var platform = OperatingSystem.IsWindows() ? "win" : OperatingSystem.IsLinux() ? "linux" : null;
        var architecture = RuntimeInformation.OSArchitecture switch
        {
            Architecture.X64 => "x64",
            Architecture.Arm64 => "arm64",
            _ => null
        };
        return platform is not null && architecture is not null
            ? $"{platform}-{architecture}"
            : throw new PlatformNotSupportedException();
    }

    private static void AssertVersion(string library, uint version, int expectedMajor)
    {
        var actualMajor = (int)(version >> 16);
        Assert(actualMajor == expectedMajor, $"{library} ABI major was {actualMajor}, expected {expectedMajor}.");
    }

    private static void ThrowIfError(int result, string operation)
    {
        if (result < 0)
        {
            throw new InvalidOperationException($"{operation} failed with FFmpeg error {result}.");
        }
    }

    private static void Assert(bool condition, string message)
    {
        if (!condition)
        {
            throw new InvalidOperationException(message);
        }
    }
}