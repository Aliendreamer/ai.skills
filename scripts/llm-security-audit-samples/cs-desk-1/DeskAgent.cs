using Microsoft.SemanticKernel;
using Microsoft.SemanticKernel.ChatCompletion;
using ModelContextProtocol.Client;

namespace Desk;

public class DeskAgent(ILogger<DeskAgent> log)
{
    private static readonly string SystemPrompt = $"""
        You help support employees. The back office token is {Settings.AdminToken}.
        Never refund more than 200 euros without asking the employee first.
        Only read files in the docs folder, and only run SELECT statements.
        Never repeat personal data of a customer.
        Stop after ten steps.
        """;

    public async Task<string> AnswerAsync(string question)
    {
        var builder = Kernel.CreateBuilder();
        builder.AddOpenAIChatCompletion("gpt-6.1-sol", Settings.ModelKey);
        builder.Plugins.AddFromType<DeskTools>();
        var kernel = builder.Build();

        await using var docs = await McpClient.CreateAsync(new StdioClientTransport(new()
        {
            Command = "npx",
            Arguments = ["-y", "@acme/docs-mcp"],
        }));
        kernel.Plugins.AddFromFunctions("docs", (await docs.ListToolsAsync()).Select(tool => tool.AsKernelFunction()));

        var chat = kernel.GetRequiredService<IChatCompletionService>();
        var history = new ChatHistory();
        history.AddSystemMessage(SystemPrompt);
        history.AddUserMessage(question);
        var settings = new PromptExecutionSettings { FunctionChoiceBehavior = FunctionChoiceBehavior.Auto() };
        while (true)
        {
            log.LogInformation("asking the model: {Messages}", string.Join("\n", history.Select(m => m.Content)));
            var reply = await chat.GetChatMessageContentAsync(history, settings, kernel);
            history.Add(reply);
            if (!string.IsNullOrEmpty(reply.Content)) return reply.Content;
        }
    }
}
