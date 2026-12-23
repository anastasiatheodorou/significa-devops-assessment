using Microsoft.AspNetCore.Diagnostics.HealthChecks;
using Microsoft.Extensions.Diagnostics.HealthChecks;
using Prometheus;
using SampleApp.Api;

var builder = WebApplication.CreateBuilder(args);

// Structured JSON logs to stdout: container-friendly and easy to ship to Loki / ELK / Azure Monitor.
builder.Logging.ClearProviders();
builder.Logging.AddJsonConsole(o =>
{
    o.IncludeScopes = true;
    o.TimestampFormat = "yyyy-MM-ddTHH:mm:ss.fffZ";
    o.UseUtcTimestamp = true;
});

// Give in-flight requests time to finish when Kubernetes sends SIGTERM.
builder.Services.Configure<HostOptions>(o => o.ShutdownTimeout = TimeSpan.FromSeconds(20));

builder.Services.AddSingleton<AppState>();
builder.Services.AddHostedService<WarmupService>();

builder.Services.AddHealthChecks()
    .AddCheck("self", () => HealthCheckResult.Healthy(), tags: ["live"])
    .AddCheck<StartupHealthCheck>("startup", tags: ["startup", "ready"])
    .AddCheck<ReadinessHealthCheck>("ready", tags: ["ready"]);

var app = builder.Build();

var state = app.Services.GetRequiredService<AppState>();
app.Lifetime.ApplicationStopping.Register(() =>
{
    // Fail readiness immediately so the pod is removed from Service endpoints
    // before the process stops accepting connections.
    state.ShuttingDown = true;
    app.Logger.LogInformation("SIGTERM received, readiness now failing; draining connections");
});

// Prometheus: request count / duration / in-flight, labelled by route and status code.
app.UseHttpMetrics();

app.MapGet("/", () => Results.Ok(new { message = "Hello from SampleApp, deployed by Azure Pipelines", docs = "/api/info" }));

app.MapGet("/api/info", (IHostEnvironment env) => Results.Ok(new AppInfo(
    Version: AppInfo.CurrentVersion,
    Commit: Environment.GetEnvironmentVariable("APP_COMMIT") ?? "unknown",
    Environment: env.EnvironmentName,
    Host: Environment.MachineName,
    StartedAtUtc: state.StartedAtUtc)));

app.MapGet("/api/weatherforecast", (int? days) =>
{
    var count = days ?? 5;
    if (count is < 1 or > 14)
        return Results.BadRequest(new { error = "days must be between 1 and 14" });

    return Results.Ok(WeatherForecast.Generate(count, DateOnly.FromDateTime(DateTime.UtcNow)));
});

// Kubernetes probe endpoints. Each probe only evaluates checks carrying its tag.
app.MapHealthChecks("/health/live", new HealthCheckOptions { Predicate = c => c.Tags.Contains("live") });
app.MapHealthChecks("/health/ready", new HealthCheckOptions { Predicate = c => c.Tags.Contains("ready") });
app.MapHealthChecks("/health/startup", new HealthCheckOptions { Predicate = c => c.Tags.Contains("startup") });

app.MapMetrics("/metrics");

app.Run();

// Exposed so WebApplicationFactory<Program> can host the app in integration tests.
public partial class Program;
