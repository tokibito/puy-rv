unit Rv.Resume_test;

// Takes a snapshot of the booted machine and goes on from it.

interface

implementation

uses
  Puy.Testing,
  Rv.Guest,
  System.Diagnostics,
  System.IOUtils,
  System.SysUtils;

[Test]
procedure GoesOnFromASnapshot;
begin
  var Path := TPath.Combine(
    TPath.GetTempPath,
    'puyrv-' + TGUID.NewGuid.ToString.Substring(1, 8) + '.zst'
  );
  try
    var Boot := TGuest.Create([
      ImagePath,
      '--instruction-clock',
      '20',
      '--until',
      Prompt,
      '--save',
      Path
    ]);
    Boot.Expect(Prompt);
    Assert(Boot.Finish = 0);

    var Guest := TGuest.Create(['--resume', Path]);
    // The console of the snapshot comes back
    Guest.Expect('Linux version ');
    Guest.Expect(Prompt);
    Assert(Guest.Command('uname -a').Contains('riscv32 GNU/Linux'));
    // The time goes on from that of the snapshot, as fast as that of the host
    var Watch := TStopwatch.StartNew;
    var Text := Guest.Command('cat /proc/uptime; sleep 2; cat /proc/uptime');
    var Elapsed := Watch.ElapsedMilliseconds;
    var Lines := Text.Split([#10]);
    var First := StrToFloat(Lines[0].Split([' '])[0]);
    var Second := StrToFloat(Lines[1].Split([' '])[0]);
    Assert(First < 60, Text);
    Assert((Second - First > 1.9) and (Second - First < 2.7), Text);
    Assert((Elapsed > 1900) and (Elapsed < 3500), IntToStr(Elapsed));
    Guest.Send('poweroff'#10);
    Guest.Expect('Power down');
    Assert(Guest.Finish = 0);
  finally
    if TFile.Exists(Path) then
      TFile.Delete(Path);
  end;
end;

end.
