unit Rv.Snapshot;

// The state of a machine as bytes, compressed with Zstandard. Inside:
//
//   8 bytes   the magic number 'PUYRVSN1'
//   4 bytes   the size of the RAM
//   4 bytes   the count of the numbers of the state, then 8 bytes for each (TMachine.SaveState)
//   4 bytes   the length of the text, then the text: the end of what the console showed
//   the pages of the RAM that are not all zeros: 4 bytes for the number of the page, then its
//   4096 bytes; the number -1 ends them
//
// The numbers are little-endian.

interface

uses
  Rv.Machine,
  System.SysUtils;

type
  ESnapshotError = class(Exception);

function SaveSnapshot(Machine: TMachine; const Console: TBytes): TBytes;
function LoadSnapshot(const Bytes: TBytes; out Console: TBytes): TMachine;

implementation

uses
  Puy.Bytes,
  Puy.Zstd,
  System.Generics.Collections;

const
  Magic = 'PUYRVSN1';
  PageWords = 1024;
  PageBytes = PageWords * 4;

procedure Put32(var B: TBytes; var At: Integer; Value: Integer);
begin
  WriteInteger(B, At, Value);
  Inc(At, 4);
end;

// Raises an exception unless Count more bytes follow
procedure Need(const B: TBytes; At: Integer; Count: Int64);
begin
  if (Count < 0) or (At + Count > Length(B)) then
    raise ESnapshotError.Create('the snapshot is cut short');
end;

function Get32(const B: TBytes; var At: Integer): Integer;
begin
  Need(B, At, 4);
  Result := ReadInteger(B, At);
  Inc(At, 4);
end;

function SaveSnapshot(Machine: TMachine; const Console: TBytes): TBytes;
begin
  var State := Machine.SaveState;
  var Pages := Machine.RamSize div PageBytes;
  var Used: TArray<Boolean>;
  SetLength(Used, Pages);
  var Count := 0;
  for var P := 0 to Pages - 1 do
    if not Machine.RamIndexIsZero(P * PageWords, PageWords) then
    begin
      Used[P] := True;
      Inc(Count);
    end;
  var Raw: TBytes;
  SetLength(Raw, 24 + Length(State) * 8 + Length(Console) + Count * (PageBytes + 4));
  var At := 0;
  for var C in Magic do
  begin
    Raw[At] := Ord(C);
    Inc(At);
  end;
  Put32(Raw, At, Machine.RamSize);
  Put32(Raw, At, Length(State));
  ArrayToBytes(State, 0, Length(State), Raw, At);
  Inc(At, Length(State) * 8);
  Put32(Raw, At, Length(Console));
  TArray.Copy<Byte>(Console, Raw, 0, At, Length(Console));
  Inc(At, Length(Console));
  for var P := 0 to Pages - 1 do
    if Used[P] then
    begin
      Put32(Raw, At, P);
      ArrayToBytes(Machine.GetWords(P * PageWords, PageWords), 0, PageWords, Raw, At);
      Inc(At, PageBytes);
    end;
  Put32(Raw, At, -1);
  ZstdCompress(Raw, Result);
end;

function LoadSnapshot(const Bytes: TBytes; out Console: TBytes): TMachine;
begin
  var Raw: TBytes;
  ZstdDecompress(Bytes, Raw);
  if (Length(Raw) < 24) or (TEncoding.UTF8.GetString(Copy(Raw, 0, 8)) <> Magic) then
    raise ESnapshotError.Create('not a snapshot of this version of puy-rv');
  var At := 8;
  Result := TMachine.Create(Get32(Raw, At));
  var StateLength := Get32(Raw, At);
  Need(Raw, At, Int64(StateLength) * 8);
  Result.RestoreState(BytesToInt64s(Raw, At, StateLength));
  Inc(At, StateLength * 8);
  var TextLength := Get32(Raw, At);
  Need(Raw, At, TextLength);
  Console := Copy(Raw, At, TextLength);
  Inc(At, TextLength);
  while True do
  begin
    var Page := Get32(Raw, At);
    if Page < 0 then
      Break;
    Need(Raw, At, PageBytes);
    Result.WriteRam(RamBase + Int64(Page) * PageBytes, Raw, At, PageBytes);
    Inc(At, PageBytes);
  end;
end;

end.
