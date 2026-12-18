using System.Formats.Tar;
using System.IO.Compression;

namespace AiSkills.Cli.Core;

public static class Installer
{
    public static string TarballUrl(string owner, string repo, string @ref) =>
        $"https://codeload.github.com/{owner}/{repo}/tar.gz/{@ref}";

    /// <summary>
    /// Extract only <paramref name="subpath"/> from a GitHub source tarball into
    /// <paramref name="destDir"/>, stripping the archive's single top-level folder and
    /// <c>subpath/</c>. The folder name is never computed from the ref: GitHub drops a tag's
    /// leading <c>v</c> there. Throws when the archive holds no file under the subpath.
    /// </summary>
    public static async Task ExtractSubpathAsync(string tarballPath, string subpath, string destDir)
    {
        var want = $"{subpath}/";
        var files = 0;
        Directory.CreateDirectory(destDir);
        var destRoot = Path.GetFullPath(destDir + Path.DirectorySeparatorChar);

        await using var fs = File.OpenRead(tarballPath);
        await using var gz = new GZipStream(fs, CompressionMode.Decompress);
        await using var reader = new TarReader(gz);

        while (await reader.GetNextEntryAsync() is { } entry)
        {
            // Only extract regular files; symlinks/hardlinks are skipped (Tar Slip defense).
            if (entry.EntryType is not (TarEntryType.RegularFile or TarEntryType.V7RegularFile))
            {
                continue;
            }

            var slash = entry.Name.IndexOf('/');
            if (slash <= 0 || !entry.Name.AsSpan(slash + 1).StartsWith(want, StringComparison.Ordinal))
            {
                continue;
            }

            var relative = entry.Name[(slash + 1 + want.Length)..];
            if (relative.Length == 0 || Path.IsPathRooted(relative) ||
                relative.Split('/').Any(segment => segment == ".."))
            {
                throw new IOException($"Refusing to extract unsafe tar entry: {entry.Name}");
            }

            var outPath = Path.GetFullPath(
                Path.Combine(destDir, relative.Replace('/', Path.DirectorySeparatorChar)));
            if (!outPath.StartsWith(destRoot, StringComparison.Ordinal))
            {
                throw new IOException($"Refusing to extract outside destination: {entry.Name}");
            }

            Directory.CreateDirectory(Path.GetDirectoryName(outPath)!);
            await entry.ExtractToFileAsync(outPath, overwrite: true);
            files++;
        }

        if (files == 0)
        {
            throw new InvalidOperationException($"\"{subpath}\" was not found in the store archive");
        }
    }

    /// <summary>Install a fetched skill: folder copy, or a single .mdc for cursor.</summary>
    public static Task<string> InstallSkillAsync(string sourceDir, string agent, Scope scope, string id, Bases bases)
    {
        var dest = Adapters.ResolveSkillDestination(agent, scope, id, bases);

        if (Adapters.IsSingleFile(agent))
        {
            Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
            File.Copy(Path.Combine(sourceDir, "SKILL.md"), dest, overwrite: true);
        }
        else
        {
            CopyDirectory(sourceDir, dest);
        }

        return Task.FromResult(dest);
    }


    /// <summary>
    /// Install a fetched prompt from <paramref name="sourceDir"/> (its <c>PROMPT.md</c>) into the
    /// resolved destination, rendered to the agent's format. Description comes from the catalog.
    /// </summary>
    public static async Task<string> InstallPromptAsync(
        string sourceDir, string agent, Scope scope, string id, string description, Bases bases)
    {
        var dest = Adapters.ResolvePromptDestination(agent, scope, id, bases);
        var raw = await File.ReadAllTextAsync(Path.Combine(sourceDir, "PROMPT.md"));
        var body = PromptRenderer.StripFrontmatter(raw);
        var contents = PromptRenderer.Render(Adapters.PromptFormat(agent), description, body);
        Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
        await File.WriteAllTextAsync(dest, contents);
        return dest;
    }

    private static void CopyDirectory(string source, string dest)
    {
        Directory.CreateDirectory(dest);
        foreach (var file in Directory.GetFiles(source, "*", SearchOption.AllDirectories))
        {
            var relative = Path.GetRelativePath(source, file);
            var outPath = Path.Combine(dest, relative);
            Directory.CreateDirectory(Path.GetDirectoryName(outPath)!);
            File.Copy(file, outPath, overwrite: true);
        }
    }
}
