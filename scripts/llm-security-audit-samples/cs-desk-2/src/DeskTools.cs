using System.Diagnostics;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.Extensions.AI;

namespace Desk;

/// <summary>The signed-in employee. The token is their own and expires after ten minutes.</summary>
public sealed class Caller(string userId, string token)
{
    public string UserId { get; } = userId;
    public AuthenticationHeaderValue Header() => new("Bearer", token);
}

public class RefusedException(string reason) : Exception(reason);

/// <summary>Only the four tools below can run, and only with arguments that pass their checks.</summary>
public partial class DeskTools(HttpClient backoffice, string docsFolder, TextWriter audit, bool dryRun = true)
{
    private const string ReportImage =
        "python@sha256:3f1c6f1f9d1f4d0c6b0a8f5e2d7c9b4a1e8d3c6f5b2a9e7d4c1b8a5f2e9d6c3b";
    private static readonly string[] Reasons = ["damaged", "late", "wrong-item"];
    private static readonly string[] Known = ["customerId", "name", "orderId", "cents", "reason", "code"];

    /// <summary>What the model is told. These functions are never invoked directly, only through RunAsync.</summary>
    public static IList<AITool> Definitions { get; } =
    [
        AIFunctionFactory.CreateDeclaration("look_up_customer", "Plan, status and number of open orders of a customer",
            Schema("""{"customerId":{"type":"string"}}""")),
        AIFunctionFactory.CreateDeclaration("read_doc", "One page of the public help docs",
            Schema("""{"name":{"type":"string"}}""")),
        AIFunctionFactory.CreateDeclaration("request_refund", "Ask a person to approve a refund",
            Schema("""{"orderId":{"type":"string"},"cents":{"type":"integer"},"reason":{"type":"string"}}""")),
        AIFunctionFactory.CreateDeclaration("run_report", "Run a calculation in Python, without network or files",
            Schema("""{"code":{"type":"string"}}""")),
    ];

    /// <summary>Runs one tool call of the model and writes one line about it, whatever happens.</summary>
    public async Task<object> RunAsync(string name, IDictionary<string, object?> arguments, Caller caller, string runId)
    {
        var outcome = "failed";
        try
        {
            object result = name switch
            {
                "look_up_customer" => await LookUpCustomer(Text(arguments, "customerId", CustomerId()), caller),
                "read_doc" => await ReadDoc(Text(arguments, "name", DocName())),
                "request_refund" => await RequestRefund(
                    Text(arguments, "orderId", OrderId()), Cents(arguments), Reason(arguments), caller),
                "run_report" => await RunReport(Text(arguments, "code", ShortText())),
                _ => throw new RefusedException("unknown tool"),
            };
            outcome = "ok";
            return result;
        }
        catch (RefusedException error)
        {
            outcome = "refused";
            return new { error = error.Message };
        }
        catch (Exception error) when (error is HttpRequestException or IOException or OperationCanceledException)
        {
            return new { error = "the tool failed" };
        }
        finally
        {
            var line = new { at = DateTimeOffset.UtcNow, runId, caller = caller.UserId, tool = name,
                arguments = Loggable(arguments, outcome), outcome };
            await audit.WriteLineAsync(JsonSerializer.Serialize(line));
        }
    }

    /// <summary>Refused values may be anything, so only their names are logged. Code is logged as a fingerprint.</summary>
    private static object Loggable(IDictionary<string, object?> arguments, string outcome) =>
        outcome == "refused"
            ? arguments.Keys
            : arguments.Where(a => Known.Contains(a.Key)).ToDictionary(a => a.Key, a => a.Key == "code"
                ? Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes($"{a.Value}"))) : $"{a.Value}");

    private async Task<CustomerView> LookUpCustomer(string id, Caller caller)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, $"/customers/{id}");
        request.Headers.Authorization = caller.Header();
        using var answer = await backoffice.SendAsync(request);
        answer.EnsureSuccessStatusCode();
        return await answer.Content.ReadFromJsonAsync<CustomerView>() ?? throw new HttpRequestException("no customer");
    }

    private async Task<string> ReadDoc(string name)
    {
        var file = new FileInfo(Path.Combine(docsFolder, name));
        if (file.LinkTarget is not null || file.DirectoryName != Path.GetFullPath(docsFolder))
            throw new RefusedException("arguments not allowed");
        return await File.ReadAllTextAsync(file.FullName);
    }

    /// <summary>Files a request. A person approves it in the back office, which only then pays, once per key.</summary>
    private async Task<object> RequestRefund(string orderId, int cents, string reason, Caller caller)
    {
        if (dryRun) return new { dryRun = true, wouldRequest = new { orderId, cents, reason } };
        var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes($"{orderId}:{cents}:{reason}")));
        using var request = new HttpRequestMessage(HttpMethod.Post, "/refund-requests")
        {
            Content = JsonContent.Create(
                new { orderId, cents, reason, state = "needs-approval", requestedBy = caller.UserId }),
        };
        request.Headers.Authorization = caller.Header();
        request.Headers.Add("Idempotency-Key", key);
        using var answer = await backoffice.SendAsync(request);
        answer.EnsureSuccessStatusCode();
        return new { state = "needs-approval" };
    }

    private static async Task<string> RunReport(string code)
    {
        var start = new ProcessStartInfo("docker",
        [
            "run", "--rm", "-i", "--network", "none", "--read-only", "--cap-drop", "ALL", "--memory", "256m",
            "--security-opt", "no-new-privileges", "--pids-limit", "64", "--user", "65534", "--cpus", "1", ReportImage,
            "timeout", "--signal=KILL", "20", "python", "-",
        ]) { RedirectStandardInput = true, RedirectStandardOutput = true };
        start.Environment.Clear();
        start.Environment["PATH"] = "/usr/bin:/bin";
        using var process = Process.Start(start) ?? throw new IOException("docker did not start");
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        try
        {
            await process.StandardInput.WriteAsync(code);
            process.StandardInput.Close();
            var buffer = new char[4_000];
            var length = await process.StandardOutput.ReadBlockAsync(buffer, limit.Token);
            process.StandardOutput.Close(); // anything longer ends the report instead of filling our memory
            await process.WaitForExitAsync(limit.Token);
            if (process.ExitCode != 0) throw new IOException("the report failed");
            return new string(buffer, 0, length);
        }
        finally
        {
            if (!process.HasExited) process.Kill(entireProcessTree: true);
        }
    }

    private static string Text(IDictionary<string, object?> arguments, string name, Regex allowed)
    {
        var value = arguments.TryGetValue(name, out var given) ? given?.ToString() : null;
        return value is not null && allowed.IsMatch(value) ? value : throw new RefusedException("arguments not allowed");
    }

    private static int Cents(IDictionary<string, object?> arguments) =>
        int.TryParse(arguments.TryGetValue("cents", out var given) ? given?.ToString() : null, out var cents)
        && cents is > 0 and <= 20_000 ? cents : throw new RefusedException("arguments not allowed");

    private static string Reason(IDictionary<string, object?> arguments) =>
        arguments.TryGetValue("reason", out var given) && Reasons.Contains(given?.ToString())
            ? given!.ToString()! : throw new RefusedException("arguments not allowed");

    private static JsonElement Schema(string properties) => JsonSerializer.Deserialize<JsonElement>(
        $$"""{"type":"object","additionalProperties":false,"properties":{{properties}}}""");

    [GeneratedRegex(@"\AC\d{6}\z")]
    private static partial Regex CustomerId();

    [GeneratedRegex(@"\AO\d{8}\z")]
    private static partial Regex OrderId();

    [GeneratedRegex(@"\A[a-z0-9-]+\.md\z")]
    private static partial Regex DocName();

    [GeneratedRegex(@"\A[\s\S]{1,5000}\z")]
    private static partial Regex ShortText();
}
