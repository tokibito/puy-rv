unit Rv.Guest;

// A puy-rv process (dist/linux-x64/puyrv) driven by a test: what it shows is awaited, and lines
// are typed on its standard input.

interface

uses
  Puy.Process,
  System.SysUtils;

type
  TGuest = class(TRefObject)
  private
    FProcess: TChildProcess;
    FText: string;
    // Up to where the text has been looked at
    FSeen: Integer;
    function ReadMore: Boolean;
  public
    constructor Create(const Args: TArray<string>);
    // Waits until the guest shows Text (after what was awaited before); the text up to its end
    function Expect(const Text: string; Seconds: Integer = 60): string;
    procedure Send(const Text: string);
    // Types a command, and waits for its output and the next prompt
    function Command(const Line: string): string;
    // Waits for the end of the process: its exit code
    function Finish: Integer;
    property Text: string read FText;
  end;

const
  Prompt = '# ';
  Executable = 'dist/linux-x64/puyrv';

// The kernel the tests boot: PUYRV_IMAGE, or images/linux.Image
function ImagePath: string;

implementation

uses
  Puy.Tasks,
  System.IOUtils;

function ImagePath: string;
begin
  Result := GetEnvironmentVariable('PUYRV_IMAGE');
  if Result = '' then
    Result := 'images/linux.Image';
  if not TFile.Exists(Result) then
    raise Exception.Create(Result + ' is missing: take it from a release, or run image/build.sh');
  if not TFile.Exists(Executable) then
    raise Exception.Create(Executable + ' is missing: run puy build');
end;

constructor TGuest.Create(const Args: TArray<string>);
begin
  inherited Create;
  FProcess := TCommand.Create(Executable)
      .Args(Args)
      .Stdin(TStdio.Pipe)
      .Stdout(
        TStdio.Pipe
      )
      .KillOnParentExit
      .Spawn;
end;

function TGuest.ReadMore: Boolean;
begin
  var Buffer: TBytes;
  SetLength(Buffer, 4096);
  var Count := FProcess.Stdout.Read(Buffer, 0, Length(Buffer));
  FText := FText + TEncoding.UTF8.GetString(Copy(Buffer, 0, Count));
  Result := Count > 0;
end;

function TGuest.Expect(const Text: string; Seconds: Integer): string;
begin
  var Found := -1;
  try
    TTask.WithTimeout(
      Cardinal(Seconds) * 1000,
      procedure
      begin
        while True do
        begin
          Found := FText.IndexOf(Text, FSeen);
          if (Found >= 0) or not ReadMore then
            Break;
        end;
      end
    );
  except
    on E: Exception do
      raise Exception.Create(
        Format('%s while waiting for "%s"; the output so far: %s', [E.Message, Text, FText])
      );
  end;
  if Found < 0 then
    raise Exception.Create(Format('the output ended without "%s": %s', [Text, FText]));
  Result := FText.Substring(FSeen, Found + Length(Text) - FSeen);
  FSeen := Found + Length(Text);
end;

procedure TGuest.Send(const Text: string);
begin
  var Bytes := TEncoding.UTF8.GetBytes(Text);
  FProcess.Stdin.Write(Bytes, 0, Length(Bytes));
end;

function TGuest.Command(const Line: string): string;
begin
  Send(Line + #10);
  Expect(Line + #13#10);
  Result := Expect(Prompt);
end;

function TGuest.Finish: Integer;
begin
  TTask.WithTimeout(
    60000,
    procedure
    begin
      repeat
      until not ReadMore;
    end
  );
  var Status := FProcess.Wait;
  if not Status.Success and (Status.Code = 0) then
    Exit(-1);
  Result := Integer(Status.Code);
end;

end.
