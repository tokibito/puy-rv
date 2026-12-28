program PuyRv;

// The command line of puy-rv, natively and in the browser.

uses
  Puy.CommandLine,
  Puy.Console,
  Puy.Net.HttpClient,
  Rv.Boot,
  Rv.Elf,
  Rv.Machine,
  Rv.Session,
  Rv.Snapshot,
  System.Diagnostics,
  System.IOUtils,
  System.SysUtils;

type
  [Help('An RV32IMA computer that runs Linux without an MMU. In a terminal, Ctrl+A x quits.')]
  [Version('0.1.3')]
  TOptions = record
    [Positional, Help('The kernel: a flat image, as it is or compressed with Zstandard.')]
    Kernel: string;
    [Short('m'), Help('The RAM in MiB, a power of 2.'), ValueName('MIB')]
    Memory: Integer;
    [Help('Arguments for the kernel.'), ValueName('TEXT')]
    Append: string;
    [Short('r'), Help('Go on from a snapshot instead of booting a kernel.'), ValueName('FILE')]
    Resume: string;
    [Help('Write a snapshot when the run ends with --until.'), ValueName('FILE')]
    Save: string;
    [Help('End the run when the guest has written this text.'), ValueName('TEXT')]
    Until_: string;
    [Help('End the run after this many instructions.'), ValueName('N')]
    MaxInstructions: Int64;
    [
      Help('Let the time of the guest follow its instructions, N for each microsecond.'),
      ValueName('N')
    ]
    InstructionClock: Integer;
    [Help('Write the instructions, the time and the speed to standard error at the end.')]
    Stats: Boolean;
  end;

function LoadFile(const Name: string): TBytes;
begin
  if Name.StartsWith('http://') or Name.StartsWith('https://') then
  begin
    var Response := THTTPClient.Create.Get(Name);
    if Response.StatusCode <> 200 then
      raise Exception.Create(Format('%s: status %d', [Name, Response.StatusCode]));
    Exit(Response.ContentAsBytes);
  end;
  Result := TFile.ReadAllBytes(Name);
end;

function StartMachine(const Options: TOptions; out Console: TBytes): TMachine;
begin
  Console := nil;
  if Options.Resume <> '' then
    Exit(LoadSnapshot(LoadFile(Options.Resume), Console));
  Result := TMachine.Create(Options.Memory * 1024 * 1024);
  if Options.InstructionClock > 0 then
    Result.UseInstructionClock(Options.InstructionClock);
  BootKernel(Result, LoadFile(Options.Kernel), Options.Append);
end;

begin
  var Defaults := Default(TOptions);
  Defaults.Memory := 64;
  var Options := TCommandLine.Parse<TOptions>(TCommandLine.Arguments, Defaults);
  if (Options.Kernel = '') and (Options.Resume = '') then
  begin
    WriteLn(ErrOutput, 'puyrv: name a kernel or a snapshot (--resume); see --help');
    Halt(2);
  end;
  while True do
  begin
    var Console: TBytes;
    var Machine := StartMachine(Options, Console);
    var Session := TSession.Create(Machine);
    if Console <> nil then
      Session.Write(Console);
    if Options.Until_ <> '' then
      Session.StopAtText(Options.Until_);
    var First := Machine.InstructionCount;
    var Watch := TStopwatch.StartNew;
    if TConsole.IsTerminal(TStandardStream.Input) then
    begin
      // The guest gets each key at once, Ctrl+C too, and echoes it itself
      Session.UseEscape;
      TConsole.WithRawMode(
        procedure
        begin
          Session.Run(Options.MaxInstructions);
        end,
        [TRawModeOption.CtrlCAsByte]
      );
    end
    else
      Session.Run(Options.MaxInstructions);
    if Options.Stats then
    begin
      var Count := Machine.InstructionCount - First;
      var Milliseconds := Watch.ElapsedMilliseconds + 1;
      WriteLn(
        ErrOutput,
        Format(
          'puyrv: %d instructions, %d ms, %.2f million/s',
          [Count, Milliseconds, Count / Milliseconds / 1000]
        )
      );
    end;
    if (Options.Save <> '') and Session.StopTextSeen then
      TFile.WriteAllBytes(Options.Save, SaveSnapshot(Machine, Session.Tail));
    case Machine.State of
      TMachineState.Rebooting:
        // From the kernel, or from the snapshot when there is no kernel
        if Options.Kernel <> '' then
          Options.Resume := '';
      TMachineState.Failed:
      begin
        WriteLn(ErrOutput, 'puyrv: ', Machine.Failure);
        Halt(1);
      end;
    else
      Break;
    end;
  end;
end.
