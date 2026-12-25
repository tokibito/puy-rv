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

function Get16(const B: TBytes; At: Integer): Integer;
begin
  Result := B[At] or (Integer(B[At + 1]) shl 8);
end;

function Get32(const B: TBytes; At: Integer): Int64;
begin
  Result := Int64(Get16(B, At)) or (Int64(Get16(B, At + 2)) shl 16);
end;

procedure LoadElf(Machine: TMachine; const Bytes: TBytes);
begin
  if (Length(Bytes) < 52) or (Get32(Bytes, 0) <> $464C457F) or (Bytes[4] <> 1) or
      (Bytes[5] <> 1) or (Get16(Bytes, 18) <> 243) then
    raise EElfError.Create('not a 32-bit RISC-V executable');
  var Table := Integer(Get32(Bytes, 28));
  for var I := 0 to Get16(Bytes, 44) - 1 do
  begin
    var P := Table + I * Get16(Bytes, 42);
    if Get32(Bytes, P) = 1 then
      Machine.WriteRam(
        Get32(Bytes, P + 12) - $100000000,
        Bytes,
        Integer(Get32(Bytes, P + 4)),
        Integer(Get32(Bytes, P + 16))
      );
  end;
  Machine.PC := Integer(Get32(Bytes, 24) - $100000000);
end;

function FindSymbol(const Bytes: TBytes; const Name: string; out Value: Int64): Boolean;
begin
  Value := 0;
  var Sections := Integer(Get32(Bytes, 32));
  var EntrySize := Get16(Bytes, 46);
  for var I := 0 to Get16(Bytes, 48) - 1 do
  begin
    var S := Sections + I * EntrySize;
    if Get32(Bytes, S + 4) <> 2 then
      Continue;
    var Symbols := Integer(Get32(Bytes, S + 16));
    var Strings := Integer(Get32(Bytes, Sections + Integer(Get32(Bytes, S + 24)) * EntrySize + 16));
    for var N := 0 to Integer(Get32(Bytes, S + 20)) div 16 - 1 do
    begin
      var At := Strings + Integer(Get32(Bytes, Symbols + N * 16));
      var J := 1;
      while (J <= Length(Name)) and (Bytes[At] = Ord(Name[J])) do
      begin
        Inc(At);
        Inc(J);
      end;
      if (J > Length(Name)) and (Bytes[At] = 0) then
      begin
        Value := Get32(Bytes, Symbols + N * 16 + 4) - $100000000;
        Exit(True);
      end;
    end;
  end;
  Result := False;
end;

end.
