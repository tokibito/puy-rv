unit Rv.RiscvTests_test;

// Runs the programs of riscv-tests (scripts/build-riscv-tests.sh builds them). A program ends by
// writing 1 (passed) or twice the number of the failed case plus 1 to `tohost`.

interface

implementation

uses
  Puy.Testing,
  Rv.Elf,
  Rv.Machine,
  System.IOUtils,
  System.SysUtils;

const
  Folder = 'build/riscv-tests';

procedure RunSuite(const Prefix: string; Expected: Integer);
begin
  if not TDirectory.Exists(Folder) then
    raise Exception.Create('run scripts/build-riscv-tests.sh first');
  var Count := 0;
  var Failures := '';
  for var Path in TDirectory.GetFiles(Folder, Prefix + '-p-*') do
  begin
    Inc(Count);
    var Bytes := TFile.ReadAllBytes(Path);
    var Machine := TMachine.Create(1 shl 20);
    LoadElf(Machine, Bytes);
    var ToHost: Int64;
    Assert(FindSymbol(Bytes, 'tohost', ToHost));
    var Value := 0;
    while (Value = 0) and (Machine.InstructionCount < 1000000) and
        (Machine.State = TMachineState.Running) do
    begin
      Machine.Run(1000);
      Value := Machine.ReadWord(ToHost);
    end;
    if Value <> 1 then
      Failures := Failures + Format('%s: case %d; ', [TPath.GetFileName(Path), Value shr 1]);
  end;
  Assert(Failures = '', Failures);
  Assert(Count = Expected, Format('%d programs instead of %d', [Count, Expected]));
end;

[Test]
procedure Rv32ui;
begin
  RunSuite('rv32ui', 43);
end;

[Test]
procedure Rv32um;
begin
  RunSuite('rv32um', 8);
end;

[Test]
procedure Rv32ua;
begin
  RunSuite('rv32ua', 10);
end;

end.
