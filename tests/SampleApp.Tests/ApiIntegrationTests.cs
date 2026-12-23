using System.Net;
using System.Net.Http.Json;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using SampleApp.Api;

namespace SampleApp.Tests;

/// <summary>Spins up the real ASP.NET pipeline in-memory (no Docker / network needed in CI).</summary>
public class ApiIntegrationTests(WebApplicationFactory<Program> factory) : IClassFixture<WebApplicationFactory<Program>>
{
    private readonly HttpClient _client = factory.CreateClient();

    [Theory]
    [InlineData("/")]
    [InlineData("/api/info")]
    [InlineData("/api/weatherforecast")]
    [InlineData("/health/live")]
    [InlineData("/metrics")]
    public async Task Endpoints_return_success(string url)
    {
        var response = await _client.GetAsync(url);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    [Fact]
    public async Task Ready_and_startup_probes_pass_once_warmup_completes()
    {
        var state = factory.Services.GetRequiredService<AppState>();
        await WaitUntil(() => state.StartupComplete);

        Assert.Equal(HttpStatusCode.OK, (await _client.GetAsync("/health/startup")).StatusCode);
        Assert.Equal(HttpStatusCode.OK, (await _client.GetAsync("/health/ready")).StatusCode);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(15)]
    public async Task Weatherforecast_rejects_out_of_range_days(int days)
    {
        var response = await _client.GetAsync($"/api/weatherforecast?days={days}");
        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
    }

    [Fact]
    public async Task Weatherforecast_returns_requested_days()
    {
        var result = await _client.GetFromJsonAsync<List<WeatherForecast>>("/api/weatherforecast?days=3");
        Assert.Equal(3, result!.Count);
    }

    [Fact]
    public async Task Metrics_endpoint_exposes_http_request_metrics()
    {
        await _client.GetAsync("/api/info");
        var body = await _client.GetStringAsync("/metrics");
        Assert.Contains("http_request_duration_seconds", body);
    }

    private static async Task WaitUntil(Func<bool> condition)
    {
        for (var i = 0; i < 50 && !condition(); i++) await Task.Delay(100);
        Assert.True(condition());
    }
}

/// <summary>Readiness must fail while shutting down so Kubernetes stops routing traffic first.</summary>
public class ShutdownReadinessTests
{
    [Fact]
    public async Task Ready_probe_fails_when_shutting_down()
    {
        await using var factory = new WebApplicationFactory<Program>();
        var client = factory.CreateClient();
        factory.Services.GetRequiredService<AppState>().ShuttingDown = true;

        var response = await client.GetAsync("/health/ready");

        Assert.Equal(HttpStatusCode.ServiceUnavailable, response.StatusCode);
        Assert.Equal(HttpStatusCode.OK, (await client.GetAsync("/health/live")).StatusCode);
    }
}
