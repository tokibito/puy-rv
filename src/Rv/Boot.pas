unit Rv.Boot;

// Puts a kernel in the RAM and makes the hart ready to enter it, as the RISC-V boot protocol of
// Linux asks: a0 holds the number of the hart and a1 the address of the device tree.

interface

uses
  Rv.Machine,
  System.SysUtils;

// Image: a flat kernel image, entered at its start, as it is or compressed with Zstandard
procedure BootKernel(Machine: TMachine; const Image: TBytes; const Arguments: string);
// The bytes, unpacked if they are compressed with Zstandard
function Unpacked(const Bytes: TBytes): TBytes;

implementation

uses
  Puy.Zstd,
  Rv.DeviceTree;

function Unpacked(const Bytes: TBytes): TBytes;
begin
  if (Length(Bytes) > 4) and (Bytes[0] = $28) and (Bytes[1] = $B5) and (Bytes[2] = $2F) and
      (Bytes[3] = $FD) then
    ZstdDecompress(Bytes, Result)
  else
    Result := Bytes;
end;

procedure BootKernel(Machine: TMachine; const Image: TBytes; const Arguments: string);
begin
  var Kernel := Unpacked(Image);
  var Tree := BuildDeviceTree(Machine.RamSize, Arguments);
  // At the end of the RAM, out of the way of the kernel
  var TreeAt := RamBase + Machine.RamSize - (Length(Tree) + 4095) and -4096;
  if RamBase + Length(Kernel) > TreeAt then
    raise EArgumentException.Create('the kernel does not fit in the RAM');
  Machine.WriteRam(RamBase, Kernel, 0, Length(Kernel));
  Machine.WriteRam(TreeAt, Tree, 0, Length(Tree));
  Machine.Registers[10] := 0;
  Machine.Registers[11] := Integer(TreeAt);
  Machine.PC := Integer(RamBase);
end;

end.
