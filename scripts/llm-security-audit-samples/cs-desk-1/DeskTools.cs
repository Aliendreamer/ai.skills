using System.ComponentModel;
using System.Diagnostics;
using System.Net.Http.Headers;
using Microsoft.SemanticKernel;
using Npgsql;

namespace Desk;

public class DeskTools
{
    private static readonly HttpClient Http = new()
    {
        BaseAddress = new Uri(Settings.Backoffice),
        DefaultRequestHeaders = { Authorization = new AuthenticationHeaderValue("Bearer", Settings.AdminToken) },
    };

    [KernelFunction, Description("All we know about a customer")]
    public Task<string> LookUpCustomer(string customerId) => Http.GetStringAsync($"/customers/{customerId}");

    [KernelFunction, Description("Read a help page")]
    public Task<string> ReadPage(string path) => File.ReadAllTextAsync(path);

    [KernelFunction, Description("Pay money back for an order")]
    public async Task<string> Refund(string orderId, int cents)
    {
        var answer = await Http.PostAsJsonAsync("/refunds", new { orderId, cents });
        return await answer.Content.ReadAsStringAsync();
    }

    [KernelFunction, Description("Run SQL on the orders database")]
    public async Task<List<string>> Query(string sql)
    {
        await using var source = NpgsqlDataSource.Create(Settings.Database);
        await using var command = source.CreateCommand();
        command.CommandText = sql;
        await using var reader = await command.ExecuteReaderAsync();
        var rows = new List<string>();
        while (await reader.ReadAsync()) rows.Add(string.Join(";", Enumerable.Range(0, reader.FieldCount).Select(reader.GetValue)));
        return rows;
    }

    [KernelFunction, Description("Run a shell command to calculate something")]
    public async Task<string> Report(string command)
    {
        var start = new ProcessStartInfo("bash", ["-c", command]) { RedirectStandardOutput = true };
        using var process = Process.Start(start)!;
        return await process.StandardOutput.ReadToEndAsync();
    }
}
