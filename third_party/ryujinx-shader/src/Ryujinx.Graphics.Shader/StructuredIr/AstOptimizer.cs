using Ryujinx.Graphics.Shader.IntermediateRepresentation;
using System;
using System.Collections.Generic;
using System.Linq;

using static Ryujinx.Graphics.Shader.StructuredIr.AstHelper;

namespace Ryujinx.Graphics.Shader.StructuredIr
{
    static class AstOptimizer
    {
        // Ounce2NX: the memory some function of the program writes (FindMemoryWrites)
        [Flags]
        public enum MemoryWrites
        {
            None = 0,
            Buffers = 1,
            Shared = 2,
            Local = 4,
            All = Buffers | Shared | Local,
        }

        // Ounce2NX: what the program can write, in any function (helpers included) and so in any invocation of
        // the dispatch or draw. Buffers are storage and global memory together, and an image store or atomic
        // counts as a buffer write too (an image can view a buffer's memory). Memory nothing writes holds the
        // same value all through the program, so a load of it can move like a pure operation.
        public static MemoryWrites FindMemoryWrites(IReadOnlyList<Function> functions)
        {
            MemoryWrites writes = MemoryWrites.None;

            foreach (Function function in functions)
            {
                foreach (BasicBlock block in function.Blocks)
                {
                    foreach (INode node in block.Operations)
                    {
                        if (node is not Operation operation)
                        {
                            continue;
                        }

                        Instruction inst = operation.Inst & Instruction.Mask;

                        if (inst is Instruction.ImageStore or Instruction.ImageAtomic)
                        {
                            writes |= MemoryWrites.Buffers;
                        }
                        else if (inst == Instruction.Store || inst.IsAtomic())
                        {
                            writes |= Written(operation.StorageKind);
                        }
                        else if (inst is Instruction.MatrixLoad or Instruction.MatrixMultiplyAdd)
                        {
                            writes = MemoryWrites.All;
                        }

                        // A raw vector load puts its words 1 and up in local memory
                        if (operation.StorageKind == StorageKind.GlobalMemoryVector)
                        {
                            writes |= MemoryWrites.Local;
                        }
                    }
                }
            }

            return writes;
        }

        private static MemoryWrites Written(StorageKind kind)
        {
            return kind switch
            {
                StorageKind.StorageBuffer or StorageKind.GlobalMemory or StorageKind.GlobalMemoryS8 or StorageKind.GlobalMemoryS16 or
                    StorageKind.GlobalMemoryU8 or StorageKind.GlobalMemoryU16 => MemoryWrites.Buffers,
                StorageKind.SharedMemory or StorageKind.SharedMemory8 or StorageKind.SharedMemory16 => MemoryWrites.Shared,
                StorageKind.LocalMemory => MemoryWrites.Local,
                StorageKind.Output or StorageKind.OutputPerPatch => MemoryWrites.None,
                _ => MemoryWrites.All,
            };
        }

        // Ounce2NX: a load whose value no store, atomic or barrier in between can change
        private static bool LoadCannotChange(StorageKind kind, MemoryWrites writes)
        {
            return kind switch
            {
                StorageKind.ConstantBuffer or StorageKind.Input or StorageKind.InputPerPatch => true,
                StorageKind.GlobalMemoryVector => false,
                StorageKind.Output or StorageKind.OutputPerPatch => false,
                _ => (Written(kind) & writes) == 0,
            };
        }

        public static void Optimize(StructuredProgramContext context, MemoryWrites writes)
        {
            AstBlock mainBlock = context.CurrentFunction.MainBlock;

            // When debug mode is enabled, we disable expression propagation
            // (this makes comparison with the disassembly easier).
            if (!context.DebugMode)
            {
                AstBlockVisitor visitor = new(mainBlock);
                StatementMap statements = new(mainBlock);

                foreach (IAstNode node in visitor.Visit())
                {
                    // Ounce2NX: a by-reference call argument is storage, not a value (AddressTaken, from nxnative).
                    if (node is AstAssignment assignment && assignment.Destination is AstOperand propVar && !propVar.AddressTaken)
                    {
                        bool isWorthPropagating = propVar.Uses.Count == 1 || IsWorthPropagating(assignment.Source);

                        // Ounce2NX: only value trees move (CanPropagateExpression): a load moved into its use
                        // could read a value a store or a barrier in between changed.
                        // A texture operation does not move into a loop its definition is not in: it would run in every
                        // iteration instead of once.
                        if (propVar.Defs.Count == 1 && isWorthPropagating && (CanPropagateExpression(assignment.Source, writes) ||
                            CanPropagateExpression(assignment.Source, MemoryWrites.None) && LoadsReachUses(assignment, propVar, statements, writes)) &&
                            !(HasTextureOperation(assignment.Source) && UseInOtherLoop(assignment, propVar, statements)) &&
                            !AtLeastDepth(assignment.Source, context.ExpressionDepthLimit))
                        {
                            IAstNode[] uses = propVar.Uses.ToArray();

                            PropagateExpression(propVar, assignment.Source);

                            foreach (IAstNode use in uses)
                            {
                                statements.AddTree(assignment.Source, statements.Of(use));
                            }
                        }

                        // Ounce2NX: an assignment whose value nobody reads still runs its side effects (an ATOMS or
                        // RED whose result goes to RZ, such as a histogram's bin increment, was dropped here
                        // with the whole operation; so would a helper call that does an atomic).
                        if (propVar.Type == OperandType.LocalVariable && propVar.Uses.Count == 0 &&
                            !HasSideEffects(assignment.Source))
                        {
                            visitor.Block.Remove(assignment);

                            context.CurrentFunction.Locals.Remove(propVar);
                        }
                    }
                }
            }

            RemoveEmptyBlocks(mainBlock);
        }

        // Ounce2NX: the statement (a node of a block) each operation is part of, kept as expressions move into
        // their uses, for LoadsReachUses
        private sealed class StatementMap
        {
            private readonly Dictionary<IAstNode, IAstNode> _of = [];

            public StatementMap(AstBlock block)
            {
                AddBlock(block);
            }

            private void AddBlock(AstBlock block)
            {
                foreach (IAstNode node in block)
                {
                    if (node is AstBlock child)
                    {
                        AddTree(child.Condition, child);
                        AddBlock(child);
                    }
                    else
                    {
                        AddTree(node, node);
                    }
                }
            }

            // Operands are not mapped: one operand object stands for a variable everywhere it is used
            public void AddTree(IAstNode node, IAstNode statement)
            {
                if (statement == null)
                {
                    return;
                }

                if (node is AstAssignment assignment)
                {
                    _of[node] = statement;
                    AddTree(assignment.Source, statement);
                }
                else if (node is AstOperation operation)
                {
                    _of[node] = statement;

                    for (int index = 0; index < operation.SourcesCount; index++)
                    {
                        AddTree(operation.GetSource(index), statement);
                    }
                }
            }

            public IAstNode Of(IAstNode node)
            {
                return node is AstBlock ? node : _of.GetValueOrDefault(node);
            }
        }

        // Ounce2NX: whether the loads of memory the program writes in an assignment's source read the same at every
        // use: each use is in a later statement of the assignment's block, or in blocks there that are not loops,
        // and nothing that runs in between (the statements before it, the conditions of the blocks it is in, the
        // rest of its own statement) can store to that memory, do an atomic on it, call a function or wait at a
        // barrier. Gives up (false) past a few thousand nodes, so large shaders stay linear.
        private static bool LoadsReachUses(AstAssignment def, AstOperand propVar, StatementMap statements, MemoryWrites writes)
        {
            int budget = 4096;

            foreach (IAstNode use in propVar.Uses)
            {
                if (statements.Of(use) is not AstNode statement || !Reaches(def, statement, writes, ref budget))
                {
                    return false;
                }
            }

            return true;
        }

        private static bool Reaches(AstAssignment def, AstNode statement, MemoryWrites writes, ref int budget)
        {
            // The use's own statement: its other operations run first (operands are evaluated before the
            // operation), and a loop's condition runs again after its body
            if (statement is AstBlock useBlock ? useBlock.Type is AstBlockType.While or AstBlockType.DoWhile || MayWrite(useBlock.Condition, writes, ref budget)
                                               : MayWrite(statement, writes, ref budget, skipRoot: true))
            {
                return false;
            }

            AstNode inner = statement;

            while (inner.Parent != def.Parent)
            {
                AstBlock block = inner.Parent;

                if (block == null || block.Type is AstBlockType.While or AstBlockType.DoWhile or AstBlockType.Main ||
                    MayWrite(block.Condition, writes, ref budget) || !Before(block.First, inner, writes, ref budget))
                {
                    return false;
                }

                inner = block;
            }

            // In the assignment's block: the statements after it up to the one that holds the use
            for (IAstNode node = Next(def); node != inner; node = Next(node))
            {
                if (node == null || MayWrite(node, writes, ref budget))
                {
                    return false;
                }
            }

            return true;
        }

        // Ounce2NX: whether source holds a texture fetch, sample or query (the texture operations CanPropagateExpression moves)
        private static bool HasTextureOperation(IAstNode source)
        {
            if (source is not AstOperation operation)
            {
                return false;
            }

            if ((operation.Inst & Instruction.Mask) is Instruction.TextureSample or Instruction.TextureQuerySize or
                Instruction.TextureQuerySamples)
            {
                return true;
            }

            for (int index = 0; index < operation.SourcesCount; index++)
            {
                if (HasTextureOperation(operation.GetSource(index)))
                {
                    return true;
                }
            }

            return false;
        }

        // Ounce2NX: whether a use of propVar runs in a loop that does not hold its definition (its body, or its condition,
        // which runs again in every iteration), or its statement is not known. Walks up from each use to the first block
        // that also holds the definition: no budget, so large shaders still move their fetches.
        private static bool UseInOtherLoop(AstAssignment def, AstOperand propVar, StatementMap statements)
        {
            HashSet<AstBlock> defBlocks = new();

            for (AstBlock block = def.Parent; block != null; block = block.Parent)
            {
                defBlocks.Add(block);
            }

            foreach (IAstNode use in propVar.Uses)
            {
                if (statements.Of(use) is not AstNode statement)
                {
                    return true;
                }

                if (statement is AstBlock useBlock && useBlock.Type is AstBlockType.While or AstBlockType.DoWhile &&
                    !defBlocks.Contains(useBlock))
                {
                    return true;
                }

                for (AstBlock block = statement.Parent; block != null && !defBlocks.Contains(block); block = block.Parent)
                {
                    if (block.Type is AstBlockType.While or AstBlockType.DoWhile)
                    {
                        return true;
                    }
                }
            }

            return false;
        }

        // Ounce2NX: whether the statements from first up to (not including) end write nothing (MayWrite)
        private static bool Before(IAstNode first, IAstNode end, MemoryWrites writes, ref int budget)
        {
            for (IAstNode node = first; node != end; node = Next(node))
            {
                if (node == null || MayWrite(node, writes, ref budget))
                {
                    return false;
                }
            }

            return true;
        }

        // Ounce2NX: whether running node can change memory of the classes in writes or order other invocations'
        // writes before what follows (true when the budget runs out)
        private static bool MayWrite(IAstNode node, MemoryWrites writes, ref int budget, bool skipRoot = false)
        {
            if (--budget < 0)
            {
                return true;
            }

            switch (node)
            {
                case AstBlock block:
                    if (MayWrite(block.Condition, writes, ref budget))
                    {
                        return true;
                    }

                    foreach (IAstNode child in block)
                    {
                        if (MayWrite(child, writes, ref budget))
                        {
                            return true;
                        }
                    }

                    return false;
                case AstAssignment assignment:
                    return MayWrite(assignment.Source, writes, ref budget);
                case AstOperation operation:
                    if (!skipRoot && Orders(operation, writes))
                    {
                        return true;
                    }

                    for (int index = 0; index < operation.SourcesCount; index++)
                    {
                        if (MayWrite(operation.GetSource(index), writes, ref budget))
                        {
                            return true;
                        }
                    }

                    return false;
                default:
                    return false;
            }
        }

        private static bool Orders(AstOperation operation, MemoryWrites writes)
        {
            Instruction inst = operation.Inst & Instruction.Mask;

            if (inst is Instruction.Call or Instruction.Barrier or Instruction.MemoryBarrier or Instruction.GroupMemoryBarrier or
                Instruction.SubgroupBarrier)
            {
                return true;
            }

            if (inst is Instruction.ImageStore or Instruction.ImageAtomic)
            {
                return (writes & MemoryWrites.Buffers) != 0;
            }

            return (inst == Instruction.Store || inst.IsAtomic()) && (Written(operation.StorageKind) & writes) != 0;
        }

        // Ounce2NX (from nxnative's CanPropagateExpression): propagation moves an expression to its use, so it
        // runs later, maybe under a condition. Only trees of pure operations move, on leaves that cannot
        // change: constants and locals defined once. Loads move when nothing can change what they read:
        // constant buffers, inputs, and memory the program never writes (FindMemoryWrites; NVIDIA's compiler
        // issues loads early, and kept there a compute shader of one test title needed 7 to 11 more
        // registers). Not moved: other memory loads (a store, an atomic or another invocation's write before
        // the barrier in between could change the value), texture samples (moved into a branch, their implicit derivatives come from
        // lanes that did not run the coordinates), cross-lane reads (a shuffle, ballot, vote, derivative
        // or LOD query moved into a conditional runs only in the lanes that take it: Mesa's GLSL compiler,
        // uam, makes a conditional with a call in it a branch, and a glyph shader's SHFL.UP/DOWN then read
        // a wrong column at each 14-texel tile edge), calls and atomics.
        private static bool CanPropagateExpression(IAstNode source, MemoryWrites writes)
        {
            if (source is AstOperand operand)
            {
                return operand.Type is OperandType.Constant or OperandType.Undefined ||
                    operand.Type == OperandType.LocalVariable && !operand.AddressTaken && operand.Defs.Count == 1;
            }

            if (source is not AstOperation operation)
            {
                return false;
            }

            switch (operation.Inst & Instruction.Mask)
            {
                case Instruction.Load:
                    if (!LoadCannotChange(operation.StorageKind, writes))
                    {
                        return false;
                    }
                    break;
                // Ounce2NX: a texture's size and sample count stay the same all through the program.
                case Instruction.TextureQuerySamples:
                case Instruction.TextureQuerySize:
                    break;
                // Ounce2NX: a texel fetch, a sample at an explicit level or with explicit derivatives, and a gather
                // take no implicit derivatives, so moved into a branch they read the same texels. A texture can
                // view memory the program writes (a buffer, or an image's storage), so they move like a buffer
                // load: freely when the program writes no buffer or image, else only where nothing in between
                // stores (LoadsReachUses). Kept at their definition, the fetches of one title's large compute
                // shaders held their results across thousands of instructions and doubled its spills.
                case Instruction.TextureSample:
                    if (operation is not AstTextureOperation texOp ||
                        (texOp.Flags & (TextureFlags.IntCoords | TextureFlags.LodLevel | TextureFlags.Derivatives | TextureFlags.Gather)) == 0 ||
                        (writes & MemoryWrites.Buffers) != 0)
                    {
                        return false;
                    }
                    break;
                case Instruction.Absolute:
                case Instruction.Add:
                case Instruction.BitCount:
                case Instruction.BitfieldExtractS32:
                case Instruction.BitfieldExtractU32:
                case Instruction.BitfieldInsert:
                case Instruction.BitfieldReverse:
                case Instruction.BitwiseAnd:
                case Instruction.BitwiseExclusiveOr:
                case Instruction.BitwiseNot:
                case Instruction.BitwiseOr:
                case Instruction.Ceiling:
                case Instruction.Clamp:
                case Instruction.ClampU32:
                case Instruction.CompareEqual:
                case Instruction.CompareGreater:
                case Instruction.CompareGreaterOrEqual:
                case Instruction.CompareGreaterOrEqualU32:
                case Instruction.CompareGreaterU32:
                case Instruction.CompareLess:
                case Instruction.CompareLessOrEqual:
                case Instruction.CompareLessOrEqualU32:
                case Instruction.CompareLessU32:
                case Instruction.CompareNotEqual:
                case Instruction.ConditionalSelect:
                case Instruction.ConvertFP32ToFP64:
                case Instruction.ConvertFP64ToFP32:
                case Instruction.ConvertFP32ToS32:
                case Instruction.ConvertFP32ToU32:
                case Instruction.ConvertFP64ToS32:
                case Instruction.ConvertFP64ToU32:
                case Instruction.ConvertS32ToFP32:
                case Instruction.ConvertS32ToFP64:
                case Instruction.ConvertU32ToFP32:
                case Instruction.ConvertU32ToFP64:
                case Instruction.Copy:
                case Instruction.Cosine:
                case Instruction.Divide:
                case Instruction.ExponentB2:
                case Instruction.FindLSB:
                case Instruction.FindMSBS32:
                case Instruction.FindMSBU32:
                case Instruction.Floor:
                case Instruction.FusedMultiplyAdd:
                case Instruction.IsNan:
                case Instruction.LogarithmB2:
                case Instruction.LogicalAnd:
                case Instruction.LogicalExclusiveOr:
                case Instruction.LogicalNot:
                case Instruction.LogicalOr:
                case Instruction.Maximum:
                case Instruction.MaximumU32:
                case Instruction.Minimum:
                case Instruction.MinimumU32:
                case Instruction.Modulo:
                case Instruction.Multiply:
                case Instruction.MultiplyHighS32:
                case Instruction.MultiplyHighU32:
                case Instruction.Negate:
                case Instruction.PackDouble2x32:
                case Instruction.PackHalf2x16:
                case Instruction.ReciprocalSquareRoot:
                case Instruction.Round:
                case Instruction.ShiftLeft:
                case Instruction.ShiftRightS32:
                case Instruction.ShiftRightU32:
                case Instruction.Sine:
                case Instruction.SquareRoot:
                case Instruction.Subtract:
                case Instruction.Truncate:
                case Instruction.UnpackDouble2x32:
                case Instruction.UnpackHalf2x16:
                case Instruction.VectorExtract:
                    break;
                default:
                    return false;
            }

            for (int index = 0; index < operation.SourcesCount; index++)
            {
                if (!CanPropagateExpression(operation.GetSource(index), writes))
                {
                    return false;
                }
            }

            return true;
        }

        // Ounce2NX (from nxnative): whether an expression tree writes memory or calls a function.
        private static bool HasSideEffects(IAstNode source)
        {
            if (source is not AstOperation operation)
            {
                return false;
            }

            Instruction inst = operation.Inst & Instruction.Mask;

            if (inst.IsAtomic() || inst is Instruction.Call or Instruction.ImageAtomic or Instruction.ImageStore or Instruction.Store)
            {
                return true;
            }

            for (int index = 0; index < operation.SourcesCount; index++)
            {
                if (HasSideEffects(operation.GetSource(index)))
                {
                    return true;
                }
            }

            return false;
        }

        // Ounce2NX: whether the operation tree is limit or more operations deep (IGpuAccessor.QueryHostExpressionDepthLimit;
        // never with a limit of 0). Stops at the limit, so each call costs at most the tree's top `limit` levels.
        private static bool AtLeastDepth(IAstNode node, int limit)
        {
            if (limit <= 0)
            {
                return false;
            }

            if (node is not AstOperation operation)
            {
                return false;
            }

            if (limit == 1)
            {
                return true;
            }

            for (int index = 0; index < operation.SourcesCount; index++)
            {
                if (AtLeastDepth(operation.GetSource(index), limit - 1))
                {
                    return true;
                }
            }

            return false;
        }

        private static bool IsWorthPropagating(IAstNode source)
        {
            if (source is not AstOperation srcOp)
            {
                return false;
            }

            if (!InstructionInfo.IsUnary(srcOp.Inst))
            {
                return false;
            }

            return srcOp.GetSource(0) is AstOperand || srcOp.Inst == Instruction.Copy;
        }

        private static void PropagateExpression(AstOperand propVar, IAstNode source)
        {
            IAstNode[] uses = propVar.Uses.ToArray();

            foreach (IAstNode useNode in uses)
            {
                if (useNode is AstBlock useBlock)
                {
                    useBlock.Condition = source;
                }
                else if (useNode is AstOperation useOperation)
                {
                    for (int srcIndex = 0; srcIndex < useOperation.SourcesCount; srcIndex++)
                    {
                        if (useOperation.GetSource(srcIndex) == propVar)
                        {
                            useOperation.SetSource(srcIndex, source);
                        }
                    }
                }
                else if (useNode is AstAssignment useAssignment)
                {
                    useAssignment.Source = source;
                }
            }
        }

        private static void RemoveEmptyBlocks(AstBlock mainBlock)
        {
            Queue<AstBlock> pending = new();

            pending.Enqueue(mainBlock);

            while (pending.TryDequeue(out AstBlock block))
            {
                foreach (IAstNode node in block)
                {
                    if (node is AstBlock childBlock)
                    {
                        pending.Enqueue(childBlock);
                    }
                }

                AstBlock parent = block.Parent;

                if (parent == null)
                {
                    continue;
                }

                AstBlock nextBlock = Next(block) as AstBlock;

                bool hasElse = nextBlock != null && nextBlock.Type == AstBlockType.Else;

                bool isIf = block.Type == AstBlockType.If;

                if (block.Count == 0)
                {
                    if (isIf)
                    {
                        if (hasElse)
                        {
                            nextBlock.TurnIntoIf(InverseCond(block.Condition));
                        }

                        parent.Remove(block);
                    }
                    else if (block.Type == AstBlockType.Else)
                    {
                        parent.Remove(block);
                    }
                }
                else if (isIf && parent.Type == AstBlockType.Else && parent.Count == (hasElse ? 2 : 1))
                {
                    AstBlock parentOfParent = parent.Parent;

                    parent.Remove(block);

                    parentOfParent.AddAfter(parent, block);

                    if (hasElse)
                    {
                        parent.Remove(nextBlock);

                        parentOfParent.AddAfter(block, nextBlock);
                    }

                    parentOfParent.Remove(parent);

                    block.TurnIntoElseIf();
                }
            }
        }
    }
}
