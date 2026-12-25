program Profile;

// Counts how often each operation of the instruction loop runs, and which one follows which, while
// Linux boots and a few commands run. scripts/profile-loop.sh runs it with a loop that counts.
//
//   profile.pas <image> [--weights]    --weights: write src/Rv/Loop.weights

uses
  Rv.Boot,
  Rv.Machine,
  System.Generics.Collections,
  System.Generics.Defaults,
  System.IOUtils,
  System.SysUtils;

type
  TEntry = record
    Name: string;
    Count: Int64;
  end;

const
  Commands = 'ls -l /bin'#10 +
      'i=0; while [ $i -lt 300 ]; do i=$((i+1)); done'#10 +
      'cat /bin/busybox | md5sum'#10 +
      'cat /bin/busybox | gzip | wc'#10 +
      'grep -c a /proc/kallsyms /etc/passwd'#10 +
      'sort /etc/services /etc/passwd | tail'#10;

procedure Show(const Title: string; List: TList<TEntry>; Limit: Integer);
begin
  List.Sort(
    TComparer<TEntry>.Construct(
      function(const A, B: TEntry): Integer
      begin
        if A.Count > B.Count then
          Exit(-1);
        if A.Count < B.Count then
          Exit(1);
        Result := 0;
      end
    )
  );
  var Total: Int64 := 0;
  for var E in List do
    Inc(Total, E.Count);
  WriteLn(Title);
  for var I := 0 to List.Count - 1 do
    if (I < Limit) and (List[I].Count > 0) then
      WriteLn(
        Format('  %-18s %12d %6.2f %%', [List[I].Name, List[I].Count, List[I].Count * 100 / Total])
      );
end;

begin
  var Names: TArray<string>;
  SetLength(Names, 128);
  for var Line in TFile.ReadAllLines('src/Rv/Machine.pas') do
  begin
    var Parts := Line.Trim.Split([' = ']);
    if (Length(Parts) = 2) and Parts[0].StartsWith('op') and Parts[1].EndsWith(';') then
      Names[StrToInt(Parts[1].Substring(0, Parts[1].Length - 1))] := Parts[0].Substring(2);
  end;
  var Machine := TMachine.Create(64 * 1024 * 1024);
  Machine.UseInstructionClock(20);
  BootKernel(Machine, TFile.ReadAllBytes(ParamStr(1)), '');
  var Shown := '';
  var Typed := False;
  while Machine.InstructionCount < 400000000 do
  begin
    Machine.Run(100000);
    Shown := Shown + TEncoding.UTF8.GetString(Machine.TakeOutput);
    if not Typed and Shown.Contains('# ') then
    begin
      Typed := True;
      Shown := '';
      WriteLn('prompt after ', Machine.InstructionCount, ' instructions');
      var Bytes := TEncoding.UTF8.GetBytes(Commands + 'echo fin""ished'#10);
      Machine.Receive(Bytes, Length(Bytes));
    end;
    if Shown.Contains('finished') then
      Break;
    if Machine.Waiting then
      Machine.SkipTime(Machine.MicrosecondsToTimer);
  end;
  WriteLn(Machine.InstructionCount, ' instructions');
  var Single := TList<TEntry>.Create;
  var Pairs := TList<TEntry>.Create;
  for var A := 0 to 127 do
  begin
    var E: TEntry := Default(TEntry);
    E.Name := Names[A];
    E.Count := 0;
    for var B := 0 to 127 do
    begin
      var P: TEntry := Default(TEntry);
      P.Name := Names[B] + ' ' + Names[A];
      P.Count := CountPairs[B * 128 + A];
      Pairs.Add(P);
      Inc(E.Count, P.Count);
    end;
    Single.Add(E);
  end;
  Show('operations', Single, 100);
  Show('pairs', Pairs, 60);
  if ParamStr(ParamCount) = '--weights' then
  begin
    var Text := '';
    for var E in Single do
      if (E.Name <> '') and (E.Count > 0) then
        Text := Text + Format('%s %d'#10, [E.Name, E.Count]);
    TFile.WriteAllText('src/Rv/Loop.weights', Text);
  end;
end.
