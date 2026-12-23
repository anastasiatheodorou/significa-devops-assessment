using Microsoft.Extensions.Diagnostics.HealthChecks;

namespace SampleApp.Api;

/// <summary>Process-wide lifecycle flags consumed by the health checks.</summary>
public sealed class AppState
{
    private volatile bool _startupComplete;
    private volatile bool _shuttingDown;

    public DateTimeOffset StartedAtUtc { get; } = DateTimeOffset.UtcNow;
    public bool StartupComplete { get => _startupComplete; set => _startupComplete = value; }
    public bool ShuttingDown { get => _shuttingDown; set => _shuttingDown = value; }
}

/// <summary>
/// Simulates warm-up work (cache priming, JIT, connection pools). Duration comes from
/// configuration (Startup__WarmupSeconds) so the startup probe can be demonstrated.
/// </summary>
public sealed class WarmupService(AppState state, IConfiguration config, ILogger<WarmupService> logger) : BackgroundService
{
    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var seconds = config.GetValue("Startup:WarmupSeconds", 0);
        if (seconds > 0)
        {
            logger.LogInformation("Warming up for {Seconds}s", seconds);
            await Task.Delay(TimeSpan.FromSeconds(seconds), stoppingToken);
        }
        state.StartupComplete = true;
        logger.LogInformation("Startup complete");
    }
}

public sealed class StartupHealthCheck(AppState state) : IHealthCheck
{
    public Task<HealthCheckResult> CheckHealthAsync(HealthCheckContext context, CancellationToken ct = default) =>
        Task.FromResult(state.StartupComplete
            ? HealthCheckResult.Healthy("Startup complete")
            : HealthCheckResult.Unhealthy("Still warming up"));
}

public sealed class ReadinessHealthCheck(AppState state) : IHealthCheck
{
    public Task<HealthCheckResult> CheckHealthAsync(HealthCheckContext context, CancellationToken ct = default) =>
        Task.FromResult(state.ShuttingDown
            ? HealthCheckResult.Unhealthy("Shutting down")
            : HealthCheckResult.Healthy());
}
