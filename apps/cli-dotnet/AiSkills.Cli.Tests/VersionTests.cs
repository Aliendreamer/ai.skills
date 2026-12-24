using System.Diagnostics;
using AiSkills.Cli.Core;

namespace AiSkills.Cli.Tests;

public class VersionTests
{
    [Fact]
    public async Task VersionOption_PrintsThePackageVersion()
    {
        var assembly = typeof(Store).Assembly;
        var start = new ProcessStartInfo("dotnet", [assembly.Location, "--version"])
        {
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        using var process = Process.Start(start)!;
        var printed = await process.StandardOutput.ReadToEndAsync();
        await process.WaitForExitAsync();

        Assert.Equal(0, process.ExitCode);
        Assert.Equal(assembly.GetName().Version!.ToString(3), printed.Trim());
    }
}
