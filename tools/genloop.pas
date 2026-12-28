program GenLoop;

// Writes the instruction loop into src/Rv/Machine.pas, between its marks, from Loop.tmpl (the bodies) and Loop.weights (how
// often each operation runs). `case` compiles to a binary search, which does not know how often each
// label comes (FRICTION.md R-01), so the operation is found by a tree of comparisons that takes few
// steps for the frequent ones: a Huffman tree, whose leaves are numbered from left to right.
//
//   puy run tools/genloop.pas            writes the loop
//   puy run tools/genloop.pas --count    writes a loop that also counts the operations and the
//                                        pairs of them (tools/profile.pas)

uses
  System.Generics.Collections,
  System.IOUtils,
  System.SysUtils;

type
  TNode = class(TRefObject)
    Name: string;
    Body: string;
    Weight: Int64;
    Left: TNode;
    Right: TNode;
    // The lowest number of the leaves under it
    First: Integer;
    // About how many instructions of the VM the code takes
    Size: Integer;
    HasLast: Boolean;
  end;

const
  Dir = 'src/Rv/';
  NextLines = 'W := M[PC];'#10'Continue;';
  // It is number 0, which a word a store wrote has too, unless it is negative
  UndecodedOp = 'UNDECODED';
  // It has the highest number, so one comparison finds it
  LastOp = 'LW';

var
  Counting: Boolean;
  Output_: TStringBuilder;
  Names: TArray<string>;

function Expand(const Body: string): string;
begin
  Result := Body.Replace('{RS2N}', '((W shr 20) and 31)')
      .Replace(
        '{RD}',
        '(W shr 7) and 31'
      )
      .Replace('{RS1}', 'X[(W shr 15) and 31]')
      .Replace('{RS2}', 'X[(W shr 20) and 31]')
      .Replace(
        '{IMM}',
        'SmallInt(W shr 40)'
      )
      .Replace('{LIMIT}', 'if K + PC > Limit then Break;')
      .Replace('{NEXT}', NextLines);
  var At := Result.IndexOf('{CHAIN ');
  if At < 0 then
    Exit;
  var Finish := Result.IndexOf('}', At);
  var Name := Result.Substring(At + 7, Finish - At - 7);
  var Lines := 'Break;'; // each instruction has to be counted
  if not Counting then
  begin
    Lines := 'W := M[PC];'#10'if W < at' + Name + ' then Break;'#10;
    if Name <> LastOp then
      Lines := Lines + 'if W >= at' + Name + ' + OneOp then Break;'#10;
    Lines := Lines + 'PC := PC + 1;';
  end;
  Result := Result.Substring(0, At) + Lines + Result.Substring(Finish + 1);
end;

procedure Emit(const Indent, Line: string);
begin
  if Line = '' then
    Exit;
  Output_.Append(Indent).Append(Line).Append(#10);
end;

procedure EmitNode(Node: TNode; const Indent: string);
begin
  if Node.Left = nil then
  begin
    Emit(Indent, '// ' + Node.Name);
    for var Line in Node.Body.Split([#10]) do
      if Line.TrimLeft.StartsWith('# ') then
        Emit(Indent, Line.Replace('# ', '// '))
      else
        Emit(Indent, Line);
    if not (Node.Body.EndsWith(#10'Break;') or Node.Body.EndsWith('Continue;')) or
        Node.Body.Contains('while True do') then
      for var Line in NextLines.Split([#10]) do
        Emit(Indent, Line);
    Exit;
  end;
  // The branch reaches only 127 instructions; the side it skips to takes one more jump beyond
  // that. So the frequent side comes first, unless the other one is short
  var LeftFirst := Node.Left.Weight >= Node.Right.Weight;
  if LeftFirst and (Node.Left.Size > 100) and (Node.Right.Size <= 100) then
    LeftFirst := False
  else if not LeftFirst and (Node.Right.Size > 100) and (Node.Left.Size <= 100) then
    LeftFirst := True;
  var Near := Node.Left;
  var Far := Node.Right;
  var Compare: string := '<';
  if not LeftFirst then
  begin
    Near := Node.Right;
    Far := Node.Left;
    Compare := '>=';
  end;
  Emit(Indent, Format('if W %s at%s then', [Compare, Names[Node.Right.First]]));
  Emit(Indent, 'begin');
  EmitNode(Near, Indent + '  ');
  Emit(Indent, 'end;');
  EmitNode(Far, Indent);
end;

function MakeLeaf(const Name, Body: string; Weight: Int64): TNode;
begin
  Result := TNode.Create;
  Result.Name := Name;
  Result.Body := Expand(Body);
  Result.Weight := Weight;
  Result.Size := Length(Result.Body) div 9 + 2;
end;

function Join(A, B: TNode): TNode;
begin
  Result := TNode.Create;
  Result.Left := A;
  Result.Right := B;
  Result.Weight := A.Weight + B.Weight;
  Result.Size := A.Size + B.Size + 2;
  Result.HasLast := A.HasLast or B.HasLast;
end;

// Takes the lightest node out of the list
function TakeLightest(List: TList<TNode>): TNode;
begin
  var Best := 0;
  for var I := 1 to List.Count - 1 do
    if List[I].Weight < List[Best].Weight then
      Best := I;
  Result := List[Best];
  List.Delete(Best);
end;

// Puts the leaf that must have the highest number at the right end
procedure MoveLastRight(Node: TNode);
begin
  if Node.Left = nil then
    Exit;
  if Node.Left.HasLast then
  begin
    var T := Node.Left;
    Node.Left := Node.Right;
    Node.Right := T;
  end;
  MoveLastRight(Node.Right);
end;

// Splits the lightest leaf on the left side into Leaf (number 0) and itself
procedure AddFirst(Root, Leaf: TNode);
begin
  var Node := Root;
  while Node.Left.Left <> nil do
  begin
    Node := Node.Left;
    if Node.Left.Weight > Node.Right.Weight then
    begin
      var T := Node.Left;
      Node.Left := Node.Right;
      Node.Right := T;
    end;
  end;
  Node.Left := Join(Leaf, Node.Left);
end;

procedure Number(Node: TNode);
begin
  if Node.Left = nil then
  begin
    Node.First := Length(Names);
    Names := Names + [Node.Name];
    Exit;
  end;
  Number(Node.Left);
  Number(Node.Right);
  Node.First := Node.Left.First;
end;

// Puts Text between the marks Name of the source
function Splice(const Source, Name, Text: string): string;
begin
  var Start := '// <generated ' + Name + '>'#10;
  var Finish := '// </generated ' + Name + '>'#10;
  var A := Source.IndexOf(Start);
  var B := Source.IndexOf(Finish);
  if (A < 0) or (B < A) then
    raise Exception.Create('no marks for ' + Name);
  Result := Source.Substring(0, A + Length(Start)) + Text + Source.Substring(B);
end;

begin
  Counting := (ParamCount > 0) and (ParamStr(1) = '--count');
  var Weights := TDictionary<string, Int64>.Create;
  for var Line in TFile.ReadAllLines(Dir + 'Loop.weights') do
  begin
    var Parts := Line.Split([' ']);
    if Length(Parts) = 2 then
      Weights.Add(Parts[0], StrToInt64(Parts[1]));
  end;

  var Nodes := TList<TNode>.Create;
  var Undecoded: TNode := nil;
  for var Section in TFile.ReadAllText(Dir + 'Loop.tmpl').Split([#10'@op ']) do
  begin
    if Section.StartsWith('#') then
      Continue; // the comment at the top
    var Eol := Section.IndexOf(#10);
    var Name := Section.Substring(0, Eol);
    var Weight: Int64;
    if not Weights.TryGetValue(Name, Weight) then
      Weight := 0;
    var Leaf := MakeLeaf(Name, Section.Substring(Eol + 1).TrimRight, Weight * 1000 + 1);
    Leaf.HasLast := Name = LastOp;
    if Name = UndecodedOp then
      Undecoded := Leaf
    else
      Nodes.Add(Leaf);
  end;
  while Nodes.Count > 1 do
  begin
    var A := TakeLightest(Nodes);
    Nodes.Add(Join(A, TakeLightest(Nodes)));
  end;
  var Root := Nodes[0];
  MoveLastRight(Root);
  AddFirst(Root, Undecoded);
  Number(Root);

  Output_ := TStringBuilder.Create;
  for var I := 0 to High(Names) do
    Emit('  ', Format('op%s = %d;', [Names[I], I]));
  for var I := 0 to High(Names) do
    Emit('  ', Format('at%s = Int64(%d) shl 56;', [Names[I], I]));
  var Numbers := Output_.ToString;
  Output_.Clear;
  Emit('    ', 'PC := PC + 1;');
  if Counting then
  begin
    Emit('    ', 'var Op := W shr 56;');
    Emit('    ', 'if Op > ' + IntToStr(High(Names)) + ' then Op := 0;');
    Emit('    ', 'CountPairs[LastOp * 128 + Op] := CountPairs[LastOp * 128 + Op] + 1;');
    Emit('    ', 'LastOp := Op;');
  end;
  EmitNode(Root, '    ');
  var Source := TFile.ReadAllText(Dir + 'Machine.pas');
  Source := Splice(Source, 'numbers', Numbers);
  Source := Splice(Source, 'loop', Output_.ToString);
  TFile.WriteAllText(Dir + 'Machine.pas', Source);
  WriteLn(Length(Names), ' operations');
  Output_.Free;
  Nodes.Free;
  Weights.Free;
end.
