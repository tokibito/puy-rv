unit Rv.Elf;

// Loads 32-bit little-endian RISC-V executables (ELF), such as the programs of riscv-tests.

interface

uses
  Rv.Machine,
  System.SysUtils;

type
  EElfError = class(Exception);

// Copies the segments into the RAM and sets the program counter to the entry point
procedure LoadElf(Machine: TMachine; const Bytes: TBytes);
// The value of a symbol
function FindSymbol(const Bytes: TBytes; const Name: string; out Value: Int64): Boolean;

implementation

uses
  Puy.Bytes;

procedure LoadElf(Machine: TMachine; const Bytes: TBytes);
begin
  if (Length(Bytes) < 52) or (ReadCardinal(Bytes, 0) <> $464C457F) or (Bytes[4] <> 1) or
      (Bytes[5] <> 1) or (ReadWord(Bytes, 18) <> 243) then
    raise EElfError.Create('not a 32-bit RISC-V executable');
  var Table := Integer(ReadCardinal(Bytes, 28));
  for var I := 0 to ReadWord(Bytes, 44) - 1 do
  begin
    var P := Table + I * ReadWord(Bytes, 42);
    if ReadCardinal(Bytes, P) = 1 then
      Machine.WriteRam(
        ReadCardinal(Bytes, P + 12) - $100000000,
        Bytes,
        Integer(ReadCardinal(Bytes, P + 4)),
        Integer(ReadCardinal(Bytes, P + 16))
      );
  end;
  Machine.PC := Integer(ReadCardinal(Bytes, 24) - $100000000);
end;

function FindSymbol(const Bytes: TBytes; const Name: string; out Value: Int64): Boolean;
begin
  Value := 0;
  var Sections := Integer(ReadCardinal(Bytes, 32));
  var EntrySize := ReadWord(Bytes, 46);
  for var I := 0 to ReadWord(Bytes, 48) - 1 do
  begin
    var S := Sections + I * EntrySize;
    if ReadCardinal(Bytes, S + 4) <> 2 then
      Continue;
    var Symbols := Integer(ReadCardinal(Bytes, S + 16));
    var Strings := Integer(
      ReadCardinal(Bytes, Sections + Integer(ReadCardinal(Bytes, S + 24)) * EntrySize + 16)
    );
    for var N := 0 to Integer(ReadCardinal(Bytes, S + 20)) div 16 - 1 do
    begin
      var At := Strings + Integer(ReadCardinal(Bytes, Symbols + N * 16));
      var J := 1;
      while (J <= Length(Name)) and (Bytes[At] = Ord(Name[J])) do
      begin
        Inc(At);
        Inc(J);
      end;
      if (J > Length(Name)) and (Bytes[At] = 0) then
      begin
        Value := ReadCardinal(Bytes, Symbols + N * 16 + 4) - $100000000;
        Exit(True);
      end;
    end;
  end;
  Result := False;
end;

end.
