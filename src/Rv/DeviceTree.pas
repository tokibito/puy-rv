unit Rv.DeviceTree;

// Writes flattened device trees (Devicetree Specification, chapter 5) and the tree that describes
// the devices of TMachine to the kernel.

interface

uses
  System.Generics.Collections,
  System.SysUtils;

type
  TDeviceTreeWriter = class(TRefObject)
  private
    FBlocks: TArray<Byte>;
    FBlockSize: Integer;
    FStrings: TArray<Byte>;
    procedure AddByte(Value: Byte);
    procedure AddWord(Value: Int64);
    procedure AddText(const Text: string);
    procedure Align;
    function StringOffset(const Name: string): Integer;
  public
    procedure BeginNode(const Name: string);
    procedure EndNode;
    procedure Bytes(const Name: string; const Value: TBytes);
    procedure Empty(const Name: string);
    procedure Text(const Name, Value: string);
    // A list of strings
    procedure Texts(const Name: string; const Values: array of string);
    procedure Cells(const Name: string; const Values: array of Int64);
    // The whole blob
    function Finish: TBytes;
  end;

function BuildDeviceTree(RamSize: Integer; const Arguments: string): TBytes;

implementation

uses
  Rv.Machine;

const
  TokenBeginNode = 1;
  TokenEndNode = 2;
  TokenProp = 3;
  TokenEnd = 9;

procedure TDeviceTreeWriter.AddByte(Value: Byte);
begin
  if FBlockSize = Length(FBlocks) then
    SetLength(FBlocks, FBlockSize * 2 + 1024);
  FBlocks[FBlockSize] := Value;
  Inc(FBlockSize);
end;

procedure TDeviceTreeWriter.AddWord(Value: Int64);
begin
  AddByte((Value shr 24) and 255);
  AddByte((Value shr 16) and 255);
  AddByte((Value shr 8) and 255);
  AddByte(Value and 255);
end;

procedure TDeviceTreeWriter.AddText(const Text: string);
begin
  for var B in TEncoding.UTF8.GetBytes(Text) do
    AddByte(B);
  AddByte(0);
end;

procedure TDeviceTreeWriter.Align;
begin
  while FBlockSize and 3 <> 0 do
    AddByte(0);
end;

function TDeviceTreeWriter.StringOffset(const Name: string): Integer;
begin
  Result := Length(FStrings);
  FStrings := FStrings + TEncoding.UTF8.GetBytes(Name) + [0];
end;

procedure TDeviceTreeWriter.BeginNode(const Name: string);
begin
  AddWord(TokenBeginNode);
  AddText(Name);
  Align;
end;

procedure TDeviceTreeWriter.EndNode;
begin
  AddWord(TokenEndNode);
end;

procedure TDeviceTreeWriter.Bytes(const Name: string; const Value: TBytes);
begin
  AddWord(TokenProp);
  AddWord(Length(Value));
  AddWord(StringOffset(Name));
  for var B in Value do
    AddByte(B);
  Align;
end;

procedure TDeviceTreeWriter.Empty(const Name: string);
begin
  Bytes(Name, nil);
end;

procedure TDeviceTreeWriter.Text(const Name, Value: string);
begin
  Texts(Name, [Value]);
end;

procedure TDeviceTreeWriter.Texts(const Name: string; const Values: array of string);
begin
  var Joined: TBytes := nil;
  for var Value in Values do
    Joined := Joined + TEncoding.UTF8.GetBytes(Value) + [0];
  Bytes(Name, Joined);
end;

procedure TDeviceTreeWriter.Cells(const Name: string; const Values: array of Int64);
begin
  AddWord(TokenProp);
  AddWord(Length(Values) * 4);
  AddWord(StringOffset(Name));
  for var Value in Values do
    AddWord(Value);
end;

function TDeviceTreeWriter.Finish: TBytes;
begin
  AddWord(TokenEnd);
  var Blocks := Copy(FBlocks, 0, FBlockSize);
  FBlockSize := 0;
  // The header, then the empty list of reserved memory (one entry of zeros)
  const HeaderSize = 40;
  const ReservedSize = 16;
  var StringsAt := HeaderSize + ReservedSize + Length(Blocks);
  AddWord($D00DFEED);
  AddWord(StringsAt + Length(FStrings));
  AddWord(HeaderSize + ReservedSize);
  AddWord(StringsAt);
  AddWord(HeaderSize);
  AddWord(17); // the version
  AddWord(16); // the last compatible version
  AddWord(0); // the boot hart
  AddWord(Length(FStrings));
  AddWord(Length(Blocks));
  for var I := 1 to ReservedSize do
    AddByte(0);
  Result := Copy(FBlocks, 0, FBlockSize) + Blocks + FStrings;
end;

function BuildDeviceTree(RamSize: Integer; const Arguments: string): TBytes;
const
  HartInterrupts = 1;
  PlicHandle = 2;
  SysconHandle = 3;
begin
  var T := TDeviceTreeWriter.Create;
  T.BeginNode('');
  T.Cells('#address-cells', [1]);
  T.Cells('#size-cells', [1]);
  T.Text('compatible', 'puy-rv');
  T.Text('model', 'puy-rv');

  T.BeginNode('chosen');
  T.Text('stdout-path', '/soc/serial@10000000');
  if Arguments <> '' then
    T.Text('bootargs', Arguments);
  T.EndNode;

  T.BeginNode('memory@80000000');
  T.Text('device_type', 'memory');
  T.Cells('reg', [$80000000, RamSize]);
  T.EndNode;

  T.BeginNode('cpus');
  T.Cells('#address-cells', [1]);
  T.Cells('#size-cells', [0]);
  T.Cells('timebase-frequency', [TimebaseFrequency]);
  T.BeginNode('cpu@0');
  T.Text('device_type', 'cpu');
  T.Cells('reg', [0]);
  T.Text('status', 'okay');
  T.Text('compatible', 'riscv');
  T.Text('riscv,isa', 'rv32ima_zicsr_zifencei');
  T.Text('riscv,isa-base', 'rv32i');
  T.Texts('riscv,isa-extensions', ['i', 'm', 'a', 'zicsr', 'zifencei']);
  T.Text('mmu-type', 'riscv,none');
  T.BeginNode('interrupt-controller');
  T.Cells('#interrupt-cells', [1]);
  T.Empty('interrupt-controller');
  T.Text('compatible', 'riscv,cpu-intc');
  T.Cells('phandle', [HartInterrupts]);
  T.EndNode;
  T.EndNode;
  T.EndNode;

  T.BeginNode('soc');
  T.Cells('#address-cells', [1]);
  T.Cells('#size-cells', [1]);
  T.Text('compatible', 'simple-bus');
  T.Empty('ranges');

  T.BeginNode('serial@10000000');
  T.Text('compatible', 'ns16550a');
  T.Cells('reg', [UartBase, $100]);
  T.Cells('clock-frequency', [3686400]);
  T.Cells('interrupt-parent', [PlicHandle]);
  T.Cells('interrupts', [UartIrq]);
  T.EndNode;

  T.BeginNode('interrupt-controller@c000000');
  T.Text('compatible', 'sifive,plic-1.0.0');
  T.Cells('reg', [PlicBase, $400000]);
  T.Cells('#interrupt-cells', [1]);
  T.Cells('#address-cells', [0]);
  T.Empty('interrupt-controller');
  T.Cells('interrupts-extended', [HartInterrupts, 11]);
  T.Cells('riscv,ndev', [UartIrq]);
  T.Cells('phandle', [PlicHandle]);
  T.EndNode;

  T.BeginNode('timer@11000000');
  T.Texts('compatible', ['sifive,clint0', 'riscv,clint0']);
  T.Cells('reg', [ClintBase, $10000]);
  T.Cells('interrupts-extended', [HartInterrupts, 3, HartInterrupts, 7]);
  T.EndNode;

  T.BeginNode('syscon@11100000');
  T.Texts('compatible', ['syscon', 'simple-mfd']);
  T.Cells('reg', [SysconBase, $1000]);
  T.Cells('phandle', [SysconHandle]);
  T.EndNode;
  T.EndNode;

  T.BeginNode('poweroff');
  T.Text('compatible', 'syscon-poweroff');
  T.Cells('regmap', [SysconHandle]);
  T.Cells('offset', [0]);
  T.Cells('value', [$5555]);
  T.EndNode;

  T.BeginNode('reboot');
  T.Text('compatible', 'syscon-reboot');
  T.Cells('regmap', [SysconHandle]);
  T.Cells('offset', [0]);
  T.Cells('value', [$7777]);
  T.EndNode;

  T.EndNode;
  Result := T.Finish;
end;

end.
