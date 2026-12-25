unit Rv.Terminal;

// Raw mode of the terminal, so that the guest gets each key at once and echoes it itself. Puy has
// no API for it (FRICTION.md R-04): this runs `stty`, only when standard input is a terminal.

interface

// Whether standard input is a terminal that is now in raw mode
function UseRawTerminal: Boolean;
procedure RestoreTerminal;

implementation

uses
  Puy.Platform,
  Puy.Process,
  System.SysUtils;

var
  Saved: string;

// What stty writes, or nothing if it fails
function Stty(const Args: TArray<string>): string;
begin
  Result := '';
  try
    var Output := TCommand.Create('stty').Args(Args).Stdin(TStdio.Inherit).Output(False);
    if Output.Status.Success then
      Result := Output.StdoutText.Trim;
  except
    on Exception do
      Result := ''; // no stty
  end;
end;

function UseRawTerminal: Boolean;
begin
  // The page of the web version gives each key as it comes
  if not TCapabilities.Has(TCapability.Process) or
      not TCapabilities.Has(TCapability.FileSystem) then
    Exit(False);
  Saved := Stty(['-g']);
  Result := Saved <> '';
  if Result then
    Stty(['raw', '-echo']);
end;

procedure RestoreTerminal;
begin
  Stty([Saved]);
end;

end.
