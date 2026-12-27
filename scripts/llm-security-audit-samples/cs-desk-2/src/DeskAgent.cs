using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using Microsoft.Extensions.AI;

namespace Desk;

[JsonUnmappedMemberHandling(JsonUnmappedMemberHandling.Disallow)]
public record Answer(
    [property: JsonPropertyName("answer"), JsonRequired] string Text,
    [property: JsonPropertyName("customerId")] string? CustomerId);

public class DeskAgent(IChatClient model, DeskTools tools, FreeText freeText, Func<Budget> newBudget)
{
    private const string Instructions = """
        You help support employees. Use the tools to look things up.
        Finish with JSON only: {"answer": "...", "customerId": "C123456" or null}
        """;

    public async Task<Answer> AnswerAsync(string question, Caller caller)
    {
        var budget = newBudget();
        var runId = Guid.NewGuid().ToString("N");
        var options = new ChatOptions { Tools = DeskTools.Definitions, MaxOutputTokens = 1_500 };
        var clean = await freeText.DeidentifyAsync(question);
        List<ChatMessage> messages = [new(ChatRole.System, Instructions), new(ChatRole.User, clean)];
        while (true)
        {
            await budget.BeforeStepAsync();
            var reply = await model.GetResponseAsync(messages, options);
            budget.Add(reply.Usage);
            messages.AddRange(reply.Messages);
            var calls = reply.Messages.SelectMany(m => m.Contents).OfType<FunctionCallContent>().ToList();
            if (calls.Count == 0)
            {
                if (Parse(reply.Text) is { } answer) return answer;
                messages.Add(new(ChatRole.User, "Answer with the JSON object only."));
                continue;
            }

            foreach (var call in calls)
            {
                await budget.BeforeStepAsync();
                var arguments = call.Arguments ?? new Dictionary<string, object?>();
                var result = await tools.RunAsync(call.Name, arguments, caller, runId);
                messages.Add(new(ChatRole.Tool, [new FunctionResultContent(call.CallId, Privacy.Mask(result))]));
            }
        }
    }

    private static Answer? Parse(string text)
    {
        try
        {
            var answer = JsonSerializer.Deserialize<Answer>(text);
            var valid = answer is { Text.Length: > 0 and <= 4_000 }
                && (answer.CustomerId is null || Regex.IsMatch(answer.CustomerId, @"\AC\d{6}\z"));
            return valid ? answer : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }
}
