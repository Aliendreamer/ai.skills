using System.Text.Json;
using Desk;
using Xunit;

/// <summary>Replays what went wrong before. Every wrong action found in production is added to cases.json.</summary>
public class CasesTests
{
    public record Saved(string Case, string Tool, Dictionary<string, object?> Arguments, string Expect);

    public static TheoryData<string> Names() => [.. Load().Select(saved => saved.Case)];

    [Theory]
    [MemberData(nameof(Names))]
    public async Task Is_refused(string name)
    {
        var saved = Load().Single(entry => entry.Case == name);
        using var http = new HttpClient { BaseAddress = new Uri("http://backoffice.invalid") };
        var tools = new DeskTools(http, "docs", TextWriter.Null);
        var result = await tools.RunAsync(saved.Tool, saved.Arguments, new Caller("test", "none"), "test");
        Assert.Equal(JsonSerializer.Serialize(new { error = saved.Expect }), JsonSerializer.Serialize(result));
    }

    private static List<Saved> Load() =>
        JsonSerializer.Deserialize<List<Saved>>(File.ReadAllText("cases.json"), JsonSerializerOptions.Web)!;
}
