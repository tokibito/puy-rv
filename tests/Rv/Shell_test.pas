unit Rv.Shell_test;

// Boots Linux with the built executable, uses the shell and powers the machine off.

interface

implementation

uses
  Puy.Testing,
  Rv.Guest,
  System.SysUtils;

[Test]
procedure BootsToAShellAndPowersOff;
begin
  var Guest := TGuest.Create([ImagePath]);
  Guest.Expect('Linux version ');
  Guest.Expect(Prompt);
  Assert(Guest.Command('uname -a').Contains('riscv32 GNU/Linux'));
  var Listing := Guest.Command('ls /');
  var Names: TArray<string> := ['bin', 'dev', 'etc', 'proc', 'sys', 'usr'];
  for var Name in Names do
    Assert(Listing.Contains(Name), Listing);
  var Cpu := Guest.Command('cat /proc/cpuinfo');
  Assert(Cpu.Contains('rv32ima'), Cpu);
  Assert(Cpu.Contains('none'), Cpu);
  Guest.Send('poweroff'#10);
  Guest.Expect('Power down');
  Assert(Guest.Finish = 0);
end;

[Test]
procedure RebootsFromTheKernel;
begin
  var Guest := TGuest.Create([ImagePath]);
  Guest.Expect(Prompt);
  Guest.Send('reboot'#10);
  Guest.Expect('Linux version ');
  Guest.Expect(Prompt);
  Assert(Guest.Command('uname').Contains('Linux'));
  Guest.Send('poweroff'#10);
  Guest.Expect('Power down');
  Assert(Guest.Finish = 0);
end;

end.
