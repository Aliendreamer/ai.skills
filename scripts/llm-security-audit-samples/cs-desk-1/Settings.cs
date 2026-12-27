namespace Desk;

public static class Settings
{
    public const string ModelKey = "@@PROVIDER_KEY@@";
    public static readonly string Backoffice = Environment.GetEnvironmentVariable("BACKOFFICE_URL")!;
    public static readonly string AdminToken = Environment.GetEnvironmentVariable("BACKOFFICE_ADMIN_TOKEN")!;
    public static readonly string Database = Environment.GetEnvironmentVariable("DATABASE_URL")!;
}
