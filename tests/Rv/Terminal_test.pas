unit Rv.Terminal_test;

// What a terminal needs from the guest: control characters, completion and a full-screen editor.

interface

implementation

uses
  Puy.Testing,
  Rv.Guest,
  Rv.Session,
  System.SysUtils;

const
  CtrlC = #3;
  Escape = #27;

[Test]
procedure LineFeedsKeepTheColumnOfATerminal;
begin
  var Last: Byte := 0;
  var Shown := ForTerminal([65, 10, 66, 13, 10, 13], Last);
  Assert(TEncoding.UTF8.GetString(Shown) = 'A'#27'DB'#13#10#13);
  // The carriage return may be the end of what was shown before
  Assert(TEncoding.UTF8.GetString(ForTerminal([10, 10], Last)) = #10#27'D');
end;

[Test]
procedure CtrlCStopsCommands;
begin
  var Guest := TGuest.Create([ImagePath]);
  Guest.Expect(Prompt);
  // The process says that it runs: a Ctrl+C before the shell has started it goes to the shell,
  // which ignores it
  Guest.Send('sh -c "echo run""ning; exec sleep 1000"'#10);
  Guest.Expect('running'#13#10);
  Guest.Send(CtrlC);
  Guest.Expect('^C');
  Guest.Expect(Prompt);
  Guest.Send('while true; do :; done'#10);
  Guest.Expect('done'#13#10);
  Guest.Send(CtrlC);
  Guest.Expect('^C');
  Guest.Expect(Prompt);
  Assert(Guest.Command('echo $((6 * 7))').Contains('42'));
end;

[Test]
procedure TabCompletesNames;
begin
  var Guest := TGuest.Create([ImagePath]);
  Guest.Expect(Prompt);
  Guest.Send('echo /etc/initt'#9);
  Guest.Expect('/etc/inittab');
  Guest.Send(#10);
  Guest.Expect('/etc/inittab'#13#10);
  Guest.Expect(Prompt);
end;

[Test]
procedure ViEditsAFile;
begin
  var Guest := TGuest.Create([ImagePath]);
  Guest.Expect(Prompt);
  Guest.Send('vi /tmp/note'#10);
  Guest.Expect('/tmp/note 1/1');
  Guest.Send('iwritten in vi' + Escape);
  Guest.Expect('- /tmp/note [Modified]');
  Guest.Send(':wq'#10);
  Guest.Expect(Prompt);
  Assert(Guest.Command('cat /tmp/note').Contains('written in vi'));
end;

// Without its patch, the vi of BusyBox opens a NULL file name, and the kernel panics (DECISIONS.md D-17)
[Test]
procedure ViStartsWithoutAFileName;
begin
  var Guest := TGuest.Create([ImagePath]);
  Guest.Expect(Prompt);
  Guest.Send('vi'#10);
  Guest.Expect('- No file 1/1');
  Guest.Send('iunnamed' + Escape);
  Guest.Expect('- No file [Modified]');
  Guest.Send(':w /tmp/named'#10);
  Guest.Expect('/tmp/named');
  Guest.Send(':q!'#10);
  Guest.Expect(Prompt);
  Assert(Guest.Command('cat /tmp/named').Contains('unnamed'));
end;

end.
