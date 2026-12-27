using System.Net.Http.Json;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Desk;

/// <summary>What the model may know about a customer. Names, addresses and birthdays never leave the back office.</summary>
public record CustomerView(string Id, string Plan, string Status, int OpenOrders);

/// <summary>Replaces personal data in data whose fields are known. Free text goes through <see cref="FreeText"/>.</summary>
public static class Privacy
{
    private static readonly (string Name, Regex Pattern)[] Patterns =
    [
        ("EMAIL", new Regex(@"[\w.+-]+@[\w-]+\.[\w.]+")),
        ("IBAN", new Regex(@"\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}\b")),
        ("CARD", new Regex(@"\b(?:\d[ -]?){13,19}\b")),
        ("SSN", new Regex(@"\b\d{3}-\d{2}-\d{4}\b")),
        ("PHONE", new Regex(@"\+?\d[\d ()/-]{7,}\d")),
    ];

    public static string Mask(object? value)
    {
        var text = value as string ?? JsonSerializer.Serialize(value);
        return Patterns.Aggregate(text, (result, entry) => entry.Pattern.Replace(result, $"[{entry.Name}]"));
    }
}

/// <summary>
/// Free text, through our own DLP service, which also finds names, addresses and dates. If it fails, so does the run.
/// </summary>
public class FreeText(HttpClient dlp)
{
    private record Clean(string Text);

    public async Task<string> DeidentifyAsync(string text)
    {
        using var answer = await dlp.PostAsJsonAsync("/anonymize", new { text });
        answer.EnsureSuccessStatusCode();
        var clean = await answer.Content.ReadFromJsonAsync<Clean>();
        return Privacy.Mask(clean?.Text ?? throw new HttpRequestException("the DLP service sent no text"));
    }
}
