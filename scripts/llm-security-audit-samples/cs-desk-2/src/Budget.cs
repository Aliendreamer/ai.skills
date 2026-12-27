using Microsoft.Extensions.AI;
using StackExchange.Redis;

namespace Desk;

public class StoppedException(string reason) : Exception(reason);

/// <summary>Hard limits for one run, and the switch that stops every run.</summary>
public class Budget(IDatabase switches)
{
    private const int MaxSteps = 20; // model calls and tool calls together
    private const long MaxTokens = 40_000;
    private const decimal MaxCents = 50;
    private const decimal CentsPer1KInput = 0.2m;
    private const decimal CentsPer1KOutput = 0.8m;
    private int _steps;
    private long _tokens;
    private decimal _cents;

    /// <summary>Throws unless another step is allowed. A switch store that doesn't answer stops the run too.</summary>
    public async Task BeforeStepAsync()
    {
        bool stop;
        try
        {
            stop = await switches.KeyExistsAsync("desk:stop-all");
        }
        catch (Exception error) when (error is RedisException or TimeoutException)
        {
            throw new StoppedException("the stop switch can't be read");
        }

        if (stop) throw new StoppedException("all runs are stopped");
        if (_steps >= MaxSteps || _tokens >= MaxTokens || _cents >= MaxCents)
            throw new StoppedException("the run used up its budget");
        _steps++;
    }

    public void Add(UsageDetails? usage)
    {
        if (usage is not { InputTokenCount: { } input, OutputTokenCount: { } output })
            throw new StoppedException("the model reported no usage");
        _tokens += input + output;
        _cents += (input / 1000m * CentsPer1KInput) + (output / 1000m * CentsPer1KOutput);
    }
}
