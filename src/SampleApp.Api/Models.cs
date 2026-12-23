using System.Reflection;

namespace SampleApp.Api;

public sealed record AppInfo(string Version, string Commit, string Environment, string Host, DateTimeOffset StartedAtUtc)
{
    /// <summary>
    /// Version injected at build time via /p:InformationalVersion (see azure-pipelines.yml),
    /// falling back to the APP_VERSION env var set by the Kubernetes Deployment.
    /// </summary>
    public static string CurrentVersion { get; } =
        System.Environment.GetEnvironmentVariable("APP_VERSION")
        ?? typeof(AppInfo).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion
        ?? "0.0.0-local";
}

public sealed record WeatherForecast(DateOnly Date, int TemperatureC, string Summary)
{
    public int TemperatureF => 32 + (int)Math.Round(TemperatureC * 9 / 5.0);

    private static readonly string[] Summaries =
        ["Freezing", "Bracing", "Chilly", "Cool", "Mild", "Warm", "Balmy", "Hot", "Sweltering", "Scorching"];

    public static IReadOnlyList<WeatherForecast> Generate(int days, DateOnly from) =>
        Enumerable.Range(1, days)
            .Select(i =>
            {
                var temp = Random.Shared.Next(-20, 55);
                return new WeatherForecast(from.AddDays(i), temp, SummaryFor(temp));
            })
            .ToList();

    /// <summary>Deterministic mapping so the summary always agrees with the temperature.</summary>
    public static string SummaryFor(int temperatureC)
    {
        var index = Math.Clamp((temperatureC + 20) / 8, 0, Summaries.Length - 1);
        return Summaries[index];
    }
}
