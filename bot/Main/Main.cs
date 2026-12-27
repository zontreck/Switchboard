
using LibSwitchboard;
using LibSwitchboard.Args;
using NetCord;
using NetCord.Gateway;
using NetCord.Logging;
using NetCord.Rest;
using NetCord.Services;
using NetCord.Services.ApplicationCommands;
using NetCord.Services.ComponentInteractions;

namespace switchboard;

class Program
{
  static void print(string arg)
  {
    Console.WriteLine(arg);
  }
  static async Task<int> Main(string[] args)
  {

    print("  ██████  █     █░ ██▓▄▄▄█████▓ ▄████▄   ██░ ██  ▄▄▄▄    ▒█████   ▄▄▄       ██▀███  ▓█████▄ ");
    print("▒██    ▒ ▓█░ █ ░█░▓██▒▓  ██▒ ▓▒▒██▀ ▀█  ▓██░ ██▒▓█████▄ ▒██▒  ██▒▒████▄    ▓██ ▒ ██▒▒██▀ ██▌");
    print("░ ▓██▄   ▒█░ █ ░█ ▒██▒▒ ▓██░ ▒░▒▓█    ▄ ▒██▀▀██░▒██▒ ▄██▒██░  ██▒▒██  ▀█▄  ▓██ ░▄█ ▒░██   █▌");
    print("  ▒   ██▒░█░ █ ░█ ░██░░ ▓██▓ ░ ▒▓▓▄ ▄██▒░▓█ ░██ ▒██░█▀  ▒██   ██░░██▄▄▄▄██ ▒██▀▀█▄  ░▓█▄   ▌");
    print("▒██████▒▒░░██▒██▓ ░██░  ▒██▒ ░ ▒ ▓███▀ ░░▓█▒░██▓░▓█  ▀█▓░ ████▓▒░ ▓█   ▓██▒░██▓ ▒██▒░▒████▓ ");
    print("▒ ▒▓▒ ▒ ░░ ▓░▒ ▒  ░▓    ▒ ░░   ░ ░▒ ▒  ░ ▒ ░░▒░▒░▒▓███▀▒░ ▒░▒░▒░  ▒▒   ▓▒█░░ ▒▓ ░▒▓░ ▒▒▓  ▒ ");
    print("░ ░▒  ░ ░  ▒ ░ ░   ▒ ░    ░      ░  ▒    ▒ ░▒░ ░▒░▒   ░   ░ ▒ ▒░   ▒   ▒▒ ░  ░▒ ░ ▒░ ░ ▒  ▒ ");
    print("░  ░  ░    ░   ░   ▒ ░  ░      ░         ░  ░░ ░ ░    ░ ░ ░ ░ ▒    ░   ▒     ░░   ░  ░ ░  ░ ");
    print("      ░      ░     ░           ░ ░       ░  ░  ░ ░          ░ ░        ░  ░   ░        ░    ");
    print("                               ░                      ░                              ░      ");

    print("\n\n");

    await PrintServerVersion("Server version", GlobalConsts.OfficialServer);
    await PrintServerVersion("Test server version", GlobalConsts.OfficialTestServer);

    print($"Switchboard Discord Bot Version: {GlobalConsts.Version}");

    // Everything can be set with environment variables, see README.md.
    // Token is the Discord bot token. It wins over BOT_TOKEN.
    ArgumentBuilder bldr = new ArgumentBuilder();
    bldr.withStringArgument("token", required: false, value: "Discord Token, instead of the environment variable BOT_TOKEN");
    bldr.withBooleanArgument("docker", required: false, value: false);
    bldr.withBooleanArgument("help", required: false, value: false);

    Arguments defaults = bldr.Build();


    Arguments user = ArgumentParser.Parse(args);
    MemoryState ms = MemoryState.Instance;
    ms.LoadFromEnvironment(Environment.GetEnvironmentVariable);
    if (user.HasArg("token") && user.GetArgument("token")?.GetValue() is string { Length: > 0 } token) ms.DiscordToken = token;
    if (user.HasArg("help") || ms.DiscordToken == null)
    {
      print(ArgumentHelpers.GenerateHelpMessage(new List<IArgument>(defaults.GetAllArguments()), "switchboard  (OPTIONAL PARAMETERS)"));
      if (ms.DiscordToken == null) print("Set BOT_TOKEN to the token of the Discord bot. README.md lists the other settings.");
      return 1;
    }
    if (user.HasArg("docker")) ms.DockerEnv = true;

    print("Loaded provided values...");
    print($"Data Directory: {DataStore.GetDataPath()}");
    DataStore.EnsureDataExists();
    if (ms.AccessToken == null) print("SWITCHBOARD_TOKEN isn't set, so linking and proxying won't work.");
    if (ms.DockerEnv)
    {
      print(">> Running under docker");
    }

    BotToken botToken;
    try
    {
      botToken = new(ms.DiscordToken);
    }
    catch (Exception)
    {
      print("The token of the Discord bot isn't valid.");
      return 1;
    }

    GatewayClient client = new(botToken, new GatewayClientConfiguration()
    {
      Logger = new ConsoleLogger(),
      Intents = GatewayIntents.AllNonPrivileged | GatewayIntents.GuildUsers | GatewayIntents.MessageContent
    });

    // Files can be large, so this waits longer than the client for the API.
    var discordHttp = new HttpClient(new SocketsHttpHandler() { AllowAutoRedirect = false, UseCookies = false }) { Timeout = TimeSpan.FromSeconds(60) };
    var services = new BotServices(ms, client, NetworkInterface.Client, discordHttp);

    var manager = SetUp(client);
    await manager.RegisterCommandsAsync(client.Rest, client.Id);

    if (services is { Web: { } web, Connections: { } connections })
    {
      try
      {
        // Discord only offers the connection for roles once this is set. There is nothing to compare, so it is empty.
        await client.Rest.UpdateApplicationRoleConnectionMetadataRecordsAsync(client.Id, []);
      }
      catch (Exception e)
      {
        Log.Problem("Could not register the linked connection", e);
      }
      _ = KeepRunning("The web server", () => web.Run(default));
      _ = KeepRunning("Updating linked connections", () => connections.Run(default));
      print($"Linked connections: {web.ConnectUrl}, listening on port {ms.HttpPort}");
    }
    else
    {
      print("Linked connections are off. They need DISCORD_CLIENT_SECRET and PUBLIC_URL.");
    }

    await client.StartAsync(new PresenceProperties(UserStatusType.Online)
    {
      Activities = [new UserActivityProperties($"v{GlobalConsts.Version}", UserActivityType.Playing)]
    });

    await Task.Delay(-1);
    return 0;
  }

  static async Task PrintServerVersion(string label, string server)
  {
    try
    {
      var response = await NetworkInterface.GetServerVersion(server);
      print($"{label}: {response.data.product}/{response.data.version}");
    }
    catch (Exception)
    {
      print($"{label}: {server} can't be reached");
    }
  }

  static async Task KeepRunning(string what, Func<Task> work)
  {
    try
    {
      await work();
    }
    catch (Exception e)
    {
      Log.Problem($"{what} stopped", e);
    }
  }

  /// <summary>
  /// Connects the commands and the proxying to Discord's events.
  /// </summary>
  internal static ApplicationCommandServiceManager SetUp(GatewayClient client)
  {
    var asm = typeof(Program).Assembly;

    ApplicationCommandService<ApplicationCommandContext, AutocompleteInteractionContext> appCommands = new();
    ApplicationCommandService<UserCommandContext> userCommands = new();
    ApplicationCommandService<MessageCommandContext> messageCommands = new();
    ComponentInteractionService<ModalInteractionContext> modalInteractions = new();
    ComponentInteractionService<ButtonInteractionContext> buttonInts = new();

    ApplicationCommandServiceManager manager = new();
    manager.AddService(appCommands);
    manager.AddService(userCommands);
    manager.AddService(messageCommands);

    appCommands.AddModules(asm);
    userCommands.AddModules(asm);
    messageCommands.AddModules(asm);
    modalInteractions.AddModules(asm);
    buttonInts.AddModules(asm);

    client.MessageCreate += message =>
    {
      // Not awaited, so that a slow API doesn't hold up other events.
      _ = BotServices.Current.Proxy.HandleMessage(message);
      return ValueTask.CompletedTask;
    };

    client.InteractionCreate += async interaction =>
    {
      IExecutionResult result;
      switch (interaction)
      {
        case SlashCommandInteraction sci: result = await appCommands.ExecuteAsync(new ApplicationCommandContext(sci, client)); break;
        case UserCommandInteraction uci: result = await userCommands.ExecuteAsync(new UserCommandContext(uci, client)); break;
        case MessageCommandInteraction mci: result = await messageCommands.ExecuteAsync(new MessageCommandContext(mci, client)); break;
        case ModalInteraction mi: result = await modalInteractions.ExecuteAsync(new ModalInteractionContext(mi, client)); break;
        case ButtonInteraction bi: result = await buttonInts.ExecuteAsync(new ButtonInteractionContext(bi, client)); break;
        case AutocompleteInteraction ai:
          if (await appCommands.ExecuteAutocompleteAsync(new AutocompleteInteractionContext(ai, client)) is IFailResult fail) print($"Could not suggest alters: {fail.Message}");
          return;
        default: return;
      }

      if (result is not IFailResult res) return;

      // The message of an exception is for the log, not for the person.
      var text = res is IExceptionResult failure ? Commands.Replies.Explain(failure.Exception) : res.Message;
      try
      {
        await interaction.SendResponseAsync(InteractionCallback.Message(new InteractionMessageProperties() { Content = text, Flags = MessageFlags.Ephemeral }));
      }
      catch
      {

      }
    };

    return manager;
  }
}
