unit Rv.Session;

// Runs a machine with its serial line on standard input and output, until it stops.

interface

uses
  Rv.Machine,
  System.SysUtils;

type
  TSession = class(TRefObject)
  private
    FMachine: TMachine;
    FEscape: Boolean;
    FAfterEscape: Boolean;
    FQuit: Boolean;
    FStopText: TBytes;
    FMatched: Integer;
    FStopTextSeen: Boolean;
    FTail: TBytes;
    FTailSize: Integer;
    FToTerminal: Boolean;
    FLastShown: Byte;
    procedure ReadInput;
    procedure ShowOutput;
    procedure WaitForInterrupt;
    procedure Remember(const Bytes: TBytes);
    procedure Feed(const Bytes: TBytes; Count: Integer);
  public
    constructor Create(AMachine: TMachine);
    // Ctrl+A x ends the run (Ctrl+A Ctrl+A sends one Ctrl+A)
    procedure UseEscape;
    // Ends the run when the guest has written Text
    procedure StopAtText(const Text: string);
    procedure Write(const Bytes: TBytes);
    // MaxInstructions: 0 for no limit
    procedure Run(MaxInstructions: Int64 = 0);
    // The end of what the guest has written
    function Tail: TBytes;
    property StopTextSeen: Boolean read FStopTextSeen;
  end;

// What to write to a terminal whose raw mode still turns a line feed into a carriage return and a
// line feed, as TConsole.WithRawMode leaves it (FRICTION.md R-12): a line feed alone becomes ESC D,
// which goes down in the same column. Last is the byte before Bytes, and then the last of them.
function ForTerminal(const Bytes: TBytes; var Last: Byte): TBytes;

implementation

uses
  Puy.Console,
  Puy.Isolates,
  Puy.Tasks,
  System.Classes;

const
  // Between two looks at the input and the clock: about a millisecond
  SliceInstructions = 20000;
  TailLimit = 16384;
  EscapeByte = 1; // Ctrl+A

function ForTerminal(const Bytes: TBytes; var Last: Byte): TBytes;
begin
  Result := nil;
  for var B in Bytes do
  begin
    if (B = 10) and (Last <> 13) then
      Result := Result + [27, Ord('D')]
    else
      Result := Result + [B];
    Last := B;
  end;
end;

constructor TSession.Create(AMachine: TMachine);
begin
  inherited Create;
  FMachine := AMachine;
  SetLength(FTail, TailLimit * 2);
  FToTerminal := TConsole.IsTerminal(TStandardStream.Output);
end;

procedure TSession.UseEscape;
begin
  FEscape := True;
end;

procedure TSession.StopAtText(const Text: string);
begin
  FStopText := TEncoding.UTF8.GetBytes(Text);
end;

procedure TSession.Feed(const Bytes: TBytes; Count: Integer);
begin
  if not FEscape then
  begin
    FMachine.Receive(Bytes, Count);
    Exit;
  end;
  var Kept: TBytes := nil;
  for var I := 0 to Count - 1 do
    if FAfterEscape then
    begin
      FAfterEscape := False;
      if Bytes[I] = Ord('x') then
        FQuit := True
      else
        Kept := Kept + [Bytes[I]];
    end
    else if Bytes[I] = EscapeByte then
      FAfterEscape := True
    else
      Kept := Kept + [Bytes[I]];
  FMachine.Receive(Kept, Length(Kept));
end;

procedure TSession.Remember(const Bytes: TBytes);
begin
  for var B in Bytes do
  begin
    if FTailSize = Length(FTail) then
    begin
      for var I := 0 to TailLimit - 1 do
        FTail[I] := FTail[FTailSize - TailLimit + I];
      FTailSize := TailLimit;
    end;
    FTail[FTailSize] := B;
    Inc(FTailSize);
  end;
end;

function TSession.Tail: TBytes;
begin
  var Size := FTailSize;
  if Size > TailLimit then
    Size := TailLimit;
  Result := Copy(FTail, FTailSize - Size, Size);
end;

procedure TSession.Write(const Bytes: TBytes);
begin
  Remember(Bytes);
  var Shown := Bytes;
  if FToTerminal then
    Shown := ForTerminal(Bytes, FLastShown);
  TConsole.Output.Write(Shown, 0, Length(Shown));
  Flush(Output);
end;

procedure TSession.ShowOutput;
begin
  var Bytes := FMachine.TakeOutput;
  if Bytes = nil then
    Exit;
  Write(Bytes);
  if FStopText <> nil then
    for var B in Bytes do
    begin
      if B = FStopText[FMatched] then
        Inc(FMatched)
      else if B = FStopText[0] then
        FMatched := 1
      else
        FMatched := 0;
      if FMatched = Length(FStopText) then
      begin
        FStopTextSeen := True;
        FMatched := 0;
      end;
    end;
end;

var
  // What the task that reads standard input got
  Arrived: TChannel<TBytes>;

procedure TSession.ReadInput;
begin
  var Bytes: TBytes;
  while Arrived.TryReceive(Bytes) do
    Feed(Bytes, Length(Bytes));
end;

// Waits, without using the CPU, until the timer is due or something is typed
procedure TSession.WaitForInterrupt;
const
  LongestWait = 1000000;
begin
  var Micros := FMachine.MicrosecondsToTimer;
  if FMachine.HasInstructionClock then
  begin
    TTask.Yield;
    if Micros > LongestWait then
      Micros := LongestWait;
    FMachine.SkipTime(Micros + 1);
    Exit;
  end;
  if Micros > LongestWait then
    Micros := LongestWait;
  if Micros < 500 then
  begin
    TTask.Yield;
    Exit;
  end;
  var Input := Arrived.Receiving;
  if TTask.Select([Input, TTask.After(Cardinal((Micros + 999) div 1000))]) = 0 then
    Feed(Input.Value, Length(Input.Value));
end;

procedure TSession.Run(MaxInstructions: Int64);
begin
  Arrived := TChannel<TBytes>.Create(64);
  var Channel := Arrived;
  // Reading waits in a task of its own, so it never holds up the guest
  var Reader := TTask.Detached(
    procedure
    begin
      var Buffer: TBytes;
      SetLength(Buffer, 4096);
      while True do
      begin
        var Count := TConsole.Input.Read(Buffer, 0, Length(Buffer));
        if Count = 0 then
          Break;
        Channel.Send(Copy(Buffer, 0, Count));
      end;
    end
  );
  try
    while (FMachine.State = TMachineState.Running) and not FQuit and not FStopTextSeen and
        ((MaxInstructions = 0) or (FMachine.InstructionCount < MaxInstructions)) do
    begin
      FMachine.Run(SliceInstructions);
      ShowOutput;
      if FMachine.Waiting then
        WaitForInterrupt
      else
        TTask.Yield;
      ReadInput;
    end;
  finally
    Reader.Cancel;
  end;
end;

end.
