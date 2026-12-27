using Desk;

var builder = WebApplication.CreateBuilder(args);
builder.Services.AddSingleton<DeskAgent>();
var app = builder.Build();
app.MapPost("/ask", async (Question question, DeskAgent agent) =>
    Results.Content($"<article>{await agent.AnswerAsync(question.Text)}</article>", "text/html"));
app.Run();

internal record Question(string Text);
