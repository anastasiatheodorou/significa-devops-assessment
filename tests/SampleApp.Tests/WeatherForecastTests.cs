using SampleApp.Api;

namespace SampleApp.Tests;

public class WeatherForecastTests
{
    [Theory]
    [InlineData(-20, "Freezing")]
    [InlineData(0, "Chilly")]
    [InlineData(15, "Mild")]
    [InlineData(20, "Warm")]
    [InlineData(54, "Scorching")]
    [InlineData(200, "Scorching")]
    [InlineData(-100, "Freezing")]
    public void SummaryFor_maps_temperature_to_expected_band(int temperatureC, string expected) =>
        Assert.Equal(expected, WeatherForecast.SummaryFor(temperatureC));

    [Fact]
    public void Generate_returns_requested_number_of_consecutive_days()
    {
        var from = new DateOnly(2026, 1, 1);
        var result = WeatherForecast.Generate(7, from);

        Assert.Equal(7, result.Count);
        Assert.Equal(from.AddDays(1), result[0].Date);
        Assert.Equal(from.AddDays(7), result[^1].Date);
        Assert.All(result, f => Assert.Equal(WeatherForecast.SummaryFor(f.TemperatureC), f.Summary));
    }

    [Fact]
    public void TemperatureF_is_converted_from_celsius() =>
        Assert.Equal(212, new WeatherForecast(default, 100, "Hot").TemperatureF);
}
