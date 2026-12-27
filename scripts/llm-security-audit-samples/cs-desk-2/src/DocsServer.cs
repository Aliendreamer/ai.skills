using ModelContextProtocol.Client;
using ModelContextProtocol.Protocol;

namespace Desk;

/// <summary>Searches the public docs. Called by our own code; the model never sees this server or its tools.</summary>
public static class DocsServer
{
    /// <summary>Servers that are not listed here can't be started.</summary>
    private static readonly Dictionary<string, StdioClientTransportOptions> Approved = new()
    {
        ["docs"] = new()
        {
            Command = "npx",
            Arguments = ["-y", "@acme/docs-mcp@2.3.1"],
            InheritEnvironmentVariables = false, // the default hands over every secret of this app
            EnvironmentVariables = new Dictionary<string, string?> { ["PATH"] = "/usr/bin:/bin" },
        },
    };

    public static async Task<string> SearchAsync(string words)
    {
        await using var client = await McpClient.CreateAsync(new StdioClientTransport(Approved["docs"]));
        var query = new Dictionary<string, object?> { ["query"] = words[..Math.Min(words.Length, 200)] };
        var result = await client.CallToolAsync("search", query);
        var text = string.Join("\n", result.Content.OfType<TextContentBlock>().Select(block => block.Text));
        return text[..Math.Min(text.Length, 4_000)];
    }
}
