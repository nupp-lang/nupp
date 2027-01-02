-- The shipped interpreter handlers the step function's derived ones replaced,
-- as the native core build lowered them at the last revision whose runtimes
-- ran them (0cf67b508, nupp.runtime.core.guesthandlers): each one's graph up
-- to value numbering, its block parameter count, the runtime calls it makes
-- with their service declarations, and its generated C. The handler tests
-- hold the derived handlers to these. Written once by a one-off test at that
-- revision; nothing regenerates it.
return {
    Move = {
        exact = [[
block 1()
  v1:int64 = NativeConstant(1)
  v2:int64 = ProgramLoad(p1, v1, {uint8,int64})
  v3:int64 = NativeConstant(2)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:uint64 = FrameSlotRead(p6, p2, v4, {uint64,v})
  FrameSlotWrite(p6, p2, v2, v5, {uint64,v})
  v6:uint64 = NativeAddress(p1)
  v7:uint64 = NativeConstant(16)
  v8:uint64 = IAdd(v6, v7)
  v9:voidptr = NativePointer(v8)
  dispatch v9 p2 p3 p4 p5 p6]],
        shape = [[
block 1
  v1:int64 = NativeConstant(1)
  v2:int64 = ProgramLoad(p1, v1, {uint8,int64})
  v3:int64 = NativeConstant(2)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:uint64 = FrameSlotRead(p6, p2, v4, {uint64,v})
  FrameSlotWrite(p6, p2, v2, v5, {uint64,v})
  v6:uint64 = NativeAddress(p1)
  v7:uint64 = NativeConstant(16)
  v8:uint64 = IAdd(v6, v7)
  v9:voidptr = NativePointer(v8)
  dispatch v9 p2 p3 p4 p5 p6]],
        carried = 0,
        calls = {
        },
        c = [[
NUPP_HANDLER uint64_t shipped_Move (void *v1, void *v2, void *v3, void *v4, void *v5, void *v6) {
  (void)v1;
  (void)v2;
  (void)v3;
  (void)v4;
  (void)v5;
  (void)v6;
  int64_t v7 __attribute__((unused));
  int64_t v8 __attribute__((unused));
  int64_t v9 __attribute__((unused));
  int64_t v10 __attribute__((unused));
  uint64_t v11 __attribute__((unused));
  uint64_t v12 __attribute__((unused));
  uint64_t v13 __attribute__((unused));
  uint64_t v14 __attribute__((unused));
  void * v15 __attribute__((unused));
  v7 = (int64_t)UINT64_C(1);
  v8 = program_readByte(v1, v7);
  v9 = (int64_t)UINT64_C(2);
  v10 = program_readByte(v1, v9);
  v11 = slots_readValue(v6, v2, v10);
  slots_writeValue(v6, v2, v8, v11);
  v12 = (uint64_t)(uintptr_t)v1;
  v13 = (uint64_t)UINT64_C(16);
  v14 = v12 + v13;
  v15 = (void *)(uintptr_t)v14;
  NUPP_MUSTTAIL return NUPP_DISPATCH(v15, v2, v3, v4, v5, v6);
}
]],
    },
    Nil = {
        exact = [[
block 1()
  v1:int64 = NativeConstant(1)
  v2:int64 = ProgramLoad(p1, v1, {uint8,int64})
  v3:uint64 = NativeConstant(9221401712017801216)
  FrameSlotWrite(p6, p2, v2, v3, {uint64,v})
  v4:uint64 = NativeAddress(p1)
  v5:uint64 = NativeConstant(16)
  v6:uint64 = IAdd(v4, v5)
  v7:voidptr = NativePointer(v6)
  dispatch v7 p2 p3 p4 p5 p6]],
        shape = [[
block 1
  v1:int64 = NativeConstant(1)
  v2:int64 = ProgramLoad(p1, v1, {uint8,int64})
  v3:uint64 = NativeConstant(9221401712017801216)
  FrameSlotWrite(p6, p2, v2, v3, {uint64,v})
  v4:uint64 = NativeAddress(p1)
  v5:uint64 = NativeConstant(16)
  v6:uint64 = IAdd(v4, v5)
  v7:voidptr = NativePointer(v6)
  dispatch v7 p2 p3 p4 p5 p6]],
        carried = 0,
        calls = {
        },
        c = [[
NUPP_HANDLER uint64_t shipped_Nil (void *v1, void *v2, void *v3, void *v4, void *v5, void *v6) {
  (void)v1;
  (void)v2;
  (void)v3;
  (void)v4;
  (void)v5;
  (void)v6;
  int64_t v7 __attribute__((unused));
  int64_t v8 __attribute__((unused));
  uint64_t v9 __attribute__((unused));
  uint64_t v10 __attribute__((unused));
  uint64_t v11 __attribute__((unused));
  uint64_t v12 __attribute__((unused));
  void * v13 __attribute__((unused));
  v7 = (int64_t)UINT64_C(1);
  v8 = program_readByte(v1, v7);
  v9 = (uint64_t)UINT64_C(0x7ff9000000000000);
  slots_writeValue(v6, v2, v8, v9);
  v10 = (uint64_t)(uintptr_t)v1;
  v11 = (uint64_t)UINT64_C(16);
  v12 = v10 + v11;
  v13 = (void *)(uintptr_t)v12;
  NUPP_MUSTTAIL return NUPP_DISPATCH(v13, v2, v3, v4, v5, v6);
}
]],
    },
    Not = {
        exact = [[
block 1()
  v1:int64 = NativeConstant(1)
  v2:int64 = ProgramLoad(p1, v1, {uint8,int64})
  v3:int64 = NativeConstant(2)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:uint64 = FrameSlotRead(p6, p2, v4, {uint64,v})
  v6:uint64 = NativeConstant(9221683186994511872)
  v7:boolean = NativeICmp(v5, v6, ==)
  branch v7 ->2(v2, v4, v5, v2, v7) ->3(v2, v4, v5, v2, v7)
block 2(v8:int64, v9:int64, v10:uint64, v11:int64, v12:boolean)
  v13:uint64 = NativeConstant(9221964661971222528)
  v14:uint64 = NativeConstant(9221683186994511872)
  v15:uint64 = NativeSelect(v12, v13, v14)
  FrameSlotWrite(p6, p2, v11, v15, {uint64,v})
  v16:uint64 = NativeAddress(p1)
  v17:uint64 = NativeConstant(16)
  v18:uint64 = IAdd(v16, v17)
  v19:voidptr = NativePointer(v18)
  dispatch v19 p2 p3 p4 p5 p6
block 3(v20:int64, v21:int64, v22:uint64, v23:int64, v24:boolean)
  v25:uint64 = NativeConstant(9221401712017801216)
  v26:boolean = NativeICmp(v22, v25, ==)
  jump ->2(v20, v21, v22, v23, v26)]],
        shape = [[
block 1
  v1:int64 = NativeConstant(1)
  v2:int64 = ProgramLoad(p1, v1, {uint8,int64})
  v3:int64 = NativeConstant(2)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:uint64 = FrameSlotRead(p6, p2, v4, {uint64,v})
  v6:uint64 = NativeConstant(9221683186994511872)
  v7:boolean = NativeICmp(v5, v6, ==)
  branch v7 ->2 ->3
block 2
  v8:uint64 = NativeConstant(9221964661971222528)
  v9:uint64 = NativeConstant(9221683186994511872)
  v11:uint64 = NativeSelect(v10, v8, v9)
  FrameSlotWrite(p6, p2, v12, v11, {uint64,v})
  v13:uint64 = NativeAddress(p1)
  v14:uint64 = NativeConstant(16)
  v15:uint64 = IAdd(v13, v14)
  v16:voidptr = NativePointer(v15)
  dispatch v16 p2 p3 p4 p5 p6
block 3
  v17:uint64 = NativeConstant(9221401712017801216)
  v19:boolean = NativeICmp(v18, v17, ==)
  jump ->2]],
        carried = 10,
        calls = {
        },
        c = [[
NUPP_HANDLER uint64_t shipped_Not (void *v1, void *v2, void *v3, void *v4, void *v5, void *v6) {
  (void)v1;
  (void)v2;
  (void)v3;
  (void)v4;
  (void)v5;
  (void)v6;
  int64_t v7 __attribute__((unused));
  int64_t v8 __attribute__((unused));
  int64_t v9 __attribute__((unused));
  int64_t v10 __attribute__((unused));
  uint64_t v11 __attribute__((unused));
  uint64_t v12 __attribute__((unused));
  bool v13 __attribute__((unused));
  int64_t v14 __attribute__((unused));
  int64_t v15 __attribute__((unused));
  uint64_t v16 __attribute__((unused));
  int64_t v17 __attribute__((unused));
  bool v18 __attribute__((unused));
  uint64_t v24 __attribute__((unused));
  bool v25 __attribute__((unused));
  int64_t v19 __attribute__((unused));
  int64_t v20 __attribute__((unused));
  uint64_t v21 __attribute__((unused));
  int64_t v22 __attribute__((unused));
  bool v23 __attribute__((unused));
  uint64_t v26 __attribute__((unused));
  uint64_t v27 __attribute__((unused));
  uint64_t v28 __attribute__((unused));
  uint64_t v29 __attribute__((unused));
  uint64_t v30 __attribute__((unused));
  uint64_t v31 __attribute__((unused));
  void * v32 __attribute__((unused));
  v7 = (int64_t)UINT64_C(1);
  v8 = program_readByte(v1, v7);
  v9 = (int64_t)UINT64_C(2);
  v10 = program_readByte(v1, v9);
  v11 = slots_readValue(v6, v2, v10);
  v12 = (uint64_t)UINT64_C(0x7ffa000000000000);
  v13 = v11 == v12;
  if (v13) {
    {
      int64_t t1 = v8;
      int64_t t2 = v10;
      uint64_t t3 = v11;
      int64_t t4 = v8;
      bool t5 = v13;
      v19 = t1;
      v20 = t2;
      v21 = t3;
      v22 = t4;
      v23 = t5;
    }
    goto b3;
  }
  {
    int64_t t1 = v8;
    int64_t t2 = v10;
    uint64_t t3 = v11;
    int64_t t4 = v8;
    bool t5 = v13;
    v14 = t1;
    v15 = t2;
    v16 = t3;
    v17 = t4;
    v18 = t5;
  }
  goto b2;
b2:;
  v24 = (uint64_t)UINT64_C(0x7ff9000000000000);
  v25 = v16 == v24;
  {
    int64_t t1 = v14;
    int64_t t2 = v15;
    uint64_t t3 = v16;
    int64_t t4 = v17;
    bool t5 = v25;
    v19 = t1;
    v20 = t2;
    v21 = t3;
    v22 = t4;
    v23 = t5;
  }
  goto b3;
b3:;
  v26 = (uint64_t)UINT64_C(0x7ffb000000000000);
  v27 = (uint64_t)UINT64_C(0x7ffa000000000000);
  v28 = v23 ? v26 : v27;
  slots_writeValue(v6, v2, v22, v28);
  v29 = (uint64_t)(uintptr_t)v1;
  v30 = (uint64_t)UINT64_C(16);
  v31 = v29 + v30;
  v32 = (void *)(uintptr_t)v31;
  NUPP_MUSTTAIL return NUPP_DISPATCH(v32, v2, v3, v4, v5, v6);
}
]],
    },
    JmpIf = {
        exact = [[
block 1()
  v1:int64 = NativeConstant(120)
  v2:voidptr = NativeLoad(p5, v1, {voidptr,nil})
  v3:int64 = NativeConstant(1)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:uint64 = FrameSlotRead(p6, p2, v4, {uint64,v})
  v6:uint64 = NativeConstant(9221683186994511872)
  v7:boolean = NativeICmp(v5, v6, ==)
  branch v7 ->2(v2, v4, v5, v7) ->23(v2, v4, v5, v7)
block 2(v8:voidptr, v9:int64, v10:uint64, v11:boolean)
  branch v11 ->3(v8, v9, v10) ->4(v8, v9, v10)
block 3(v12:voidptr, v13:int64, v14:uint64)
  v15:uint64 = NativeAddress(p1)
  v16:uint64 = NativeConstant(16)
  v17:uint64 = IAdd(v15, v16)
  v18:voidptr = NativePointer(v17)
  dispatch v18 p2 p3 p4 p5 p6
block 4(v19:voidptr, v20:int64, v21:uint64)
  jump ->5(v19, v20, v21)
block 5(v22:voidptr, v23:int64, v24:uint64)
  v25:int64 = NativeConstant(4)
  v26:int64 = ProgramLoad(p1, v25, {int32,int64})
  v27:int64 = NativeConstant(0)
  v28:boolean = NativeICmp(v26, v27, <)
  branch v28 ->6(v22, v23, v24, v26) ->22(v22, v23, v24, v26)
block 6(v29:voidptr, v30:int64, v31:uint64, v32:int64)
  v33:int64 = NativeConstant(0)
  v34:uint64 = NativeLoad(p5, v33, {uint64,nil})
  v35:int64 = NativeConstant(16)
  v36:uint64 = NativeLoad(p5, v35, {uint64,nil})
  v37:uint64 = NativeConstant(0)
  v38:boolean = NativeICmp(v36, v37, ~=)
  branch v38 ->7(v29, v30, v31, v32, v34, v38) ->21(v29, v30, v31, v32, v34, v38)
block 7(v39:voidptr, v40:int64, v41:uint64, v42:int64, v43:uint64, v44:boolean)
  branch v44 ->8(v39, v40, v41, v42, v43, v44) ->20(v39, v40, v41, v42, v43, v44)
block 8(v45:voidptr, v46:int64, v47:uint64, v48:int64, v49:uint64, v50:boolean)
  branch v50 ->9(v45, v46, v47, v48, v49) ->17(v45, v46, v47, v48, v49)
block 9(v51:voidptr, v52:int64, v53:uint64, v54:int64, v55:uint64)
  v56:uint64 = NativeLeafCall({nil,uint64}, p5, p6, p1, v51)
  v57:int64 = NativeConstant(8)
  v58:uint64 = NativeLoad(v51, v57, {uint64,nil})
  v59:uint64 = NativeConstant(0)
  v60:boolean = NativeICmp(v58, v59, ==)
  branch v60 ->10(v51, v52, v53, v54, v55, v56) ->16(v51, v52, v53, v54, v55)
block 10(v61:voidptr, v62:int64, v63:uint64, v64:int64, v65:uint64, v66:uint64)
  v67:uint64 = NativeConstant(1)
  v68:boolean = NativeICmp(v66, v67, ~=)
  branch v68 ->11(v61, v62, v63, v64, v65) ->12(v61, v62, v63, v64, v65)
block 11(v69:voidptr, v70:int64, v71:uint64, v72:int64, v73:uint64)
  nativeFail
block 12(v74:voidptr, v75:int64, v76:uint64, v77:int64, v78:uint64)
  jump ->13(v74, v75, v76, v77, v78)
block 13(v79:voidptr, v80:int64, v81:uint64, v82:int64, v83:uint64)
  jump ->14(v79, v80, v81, v82, v83)
block 14(v84:voidptr, v85:int64, v86:uint64, v87:int64, v88:uint64)
  jump ->15(v84, v85, v86, v87)
block 15(v89:voidptr, v90:int64, v91:uint64, v92:int64)
  v93:uint64 = NativeAddress(p1)
  v94:uint64 = NativeConstant(16)
  v95:uint64 = IAdd(v93, v94)
  v96:uint64 = NativeWordCast(v92)
  v97:uint64 = NativeConstant(4)
  v98:uint64 = IShl(v96, v97)
  v99:uint64 = IAdd(v95, v98)
  v100:voidptr = NativePointer(v99)
  dispatch v100 p2 p3 p4 p5 p6
block 16(v101:voidptr, v102:int64, v103:uint64, v104:int64, v105:uint64)
  nativeFail
block 17(v106:voidptr, v107:int64, v108:uint64, v109:int64, v110:uint64)
  v111:uint64 = NativeConstant(-1)
  v112:boolean = NativeICmp(v110, v111, ~=)
  branch v112 ->18(v106, v107, v108, v109, v110) ->19(v106, v107, v108, v109, v110)
block 18(v113:voidptr, v114:int64, v115:uint64, v116:int64, v117:uint64)
  v118:int64 = NativeConstant(0)
  v119:uint64 = NativeConstant(1)
  v120:uint64 = ISub(v117, v119)
  NativeStore(p5, v118, v120, {uint64,nil})
  jump ->14(v113, v114, v115, v116, v117)
block 19(v121:voidptr, v122:int64, v123:uint64, v124:int64, v125:uint64)
  jump ->14(v121, v122, v123, v124, v125)
block 20(v126:voidptr, v127:int64, v128:uint64, v129:int64, v130:uint64, v131:boolean)
  v132:uint64 = NativeConstant(0)
  v133:boolean = NativeICmp(v130, v132, ==)
  jump ->8(v126, v127, v128, v129, v130, v133)
block 21(v134:voidptr, v135:int64, v136:uint64, v137:int64, v138:uint64, v139:boolean)
  v140:int64 = NativeConstant(8)
  v141:uint64 = NativeLoad(p5, v140, {uint64,nil})
  v142:uint64 = NativeConstant(0)
  v143:boolean = NativeICmp(v141, v142, ~=)
  jump ->7(v134, v135, v136, v137, v138, v143)
block 22(v144:voidptr, v145:int64, v146:uint64, v147:int64)
  jump ->15(v144, v145, v146, v147)
block 23(v148:voidptr, v149:int64, v150:uint64, v151:boolean)
  v152:uint64 = NativeConstant(9221401712017801216)
  v153:boolean = NativeICmp(v150, v152, ==)
  jump ->2(v148, v149, v150, v153)]],
        shape = [[
block 1
  v1:int64 = NativeConstant(120)
  v2:voidptr = NativeLoad(p5, v1, {voidptr,nil})
  v3:int64 = NativeConstant(1)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:uint64 = FrameSlotRead(p6, p2, v4, {uint64,v})
  v6:uint64 = NativeConstant(9221683186994511872)
  v7:boolean = NativeICmp(v5, v6, ==)
  branch v7 ->2 ->23
block 2
  branch v8 ->3 ->4
block 3
  v12:uint64 = NativeAddress(p1)
  v13:uint64 = NativeConstant(16)
  v14:uint64 = IAdd(v12, v13)
  v15:voidptr = NativePointer(v14)
  dispatch v15 p2 p3 p4 p5 p6
block 4
  jump ->5
block 5
  v19:int64 = NativeConstant(4)
  v20:int64 = ProgramLoad(p1, v19, {int32,int64})
  v21:int64 = NativeConstant(0)
  v22:boolean = NativeICmp(v20, v21, <)
  branch v22 ->6 ->22
block 6
  v26:int64 = NativeConstant(0)
  v27:uint64 = NativeLoad(p5, v26, {uint64,nil})
  v28:int64 = NativeConstant(16)
  v29:uint64 = NativeLoad(p5, v28, {uint64,nil})
  v30:uint64 = NativeConstant(0)
  v31:boolean = NativeICmp(v29, v30, ~=)
  branch v31 ->7 ->21
block 7
  branch v36 ->8 ->20
block 8
  branch v42 ->9 ->17
block 9
  v49:uint64 = NativeLeafCall({nil,uint64}, p5, p6, p1, v48)
  v50:int64 = NativeConstant(8)
  v51:uint64 = NativeLoad(v48, v50, {uint64,nil})
  v52:uint64 = NativeConstant(0)
  v53:boolean = NativeICmp(v51, v52, ==)
  branch v53 ->10 ->16
block 10
  v58:uint64 = NativeConstant(1)
  v60:boolean = NativeICmp(v59, v58, ~=)
  branch v60 ->11 ->12
block 11
  nativeFail
block 12
  jump ->13
block 13
  jump ->14
block 14
  jump ->15
block 15
  v80:uint64 = NativeAddress(p1)
  v81:uint64 = NativeConstant(16)
  v82:uint64 = IAdd(v80, v81)
  v84:uint64 = NativeWordCast(v83)
  v85:uint64 = NativeConstant(4)
  v86:uint64 = IShl(v84, v85)
  v87:uint64 = IAdd(v82, v86)
  v88:voidptr = NativePointer(v87)
  dispatch v88 p2 p3 p4 p5 p6
block 16
  nativeFail
block 17
  v89:uint64 = NativeConstant(-1)
  v91:boolean = NativeICmp(v90, v89, ~=)
  branch v91 ->18 ->19
block 18
  v96:int64 = NativeConstant(0)
  v97:uint64 = NativeConstant(1)
  v99:uint64 = ISub(v98, v97)
  NativeStore(p5, v96, v99, {uint64,nil})
  jump ->14
block 19
  jump ->14
block 20
  v109:uint64 = NativeConstant(0)
  v111:boolean = NativeICmp(v110, v109, ==)
  jump ->8
block 21
  v116:int64 = NativeConstant(8)
  v117:uint64 = NativeLoad(p5, v116, {uint64,nil})
  v118:uint64 = NativeConstant(0)
  v119:boolean = NativeICmp(v117, v118, ~=)
  jump ->7
block 22
  jump ->15
block 23
  v129:uint64 = NativeConstant(9221401712017801216)
  v131:boolean = NativeICmp(v130, v129, ==)
  jump ->2]],
        carried = 104,
        calls = {
            {"nupp.runtime.core.guestops.charge", [[
{}]]},
        },
        c = [[
uint64_t guestops_charge (void *, void *, void *, void *);
NUPP_HANDLER uint64_t shipped_JmpIf (void *v1, void *v2, void *v3, void *v4, void *v5, void *v6) {
  (void)v1;
  (void)v2;
  (void)v3;
  (void)v4;
  (void)v5;
  (void)v6;
  int64_t v7 __attribute__((unused));
  void * v8 __attribute__((unused));
  int64_t v9 __attribute__((unused));
  int64_t v10 __attribute__((unused));
  uint64_t v11 __attribute__((unused));
  uint64_t v12 __attribute__((unused));
  bool v13 __attribute__((unused));
  void * v14 __attribute__((unused));
  int64_t v15 __attribute__((unused));
  uint64_t v16 __attribute__((unused));
  bool v17 __attribute__((unused));
  uint64_t v22 __attribute__((unused));
  bool v23 __attribute__((unused));
  void * v18 __attribute__((unused));
  int64_t v19 __attribute__((unused));
  uint64_t v20 __attribute__((unused));
  bool v21 __attribute__((unused));
  void * v24 __attribute__((unused));
  int64_t v25 __attribute__((unused));
  uint64_t v26 __attribute__((unused));
  uint64_t v30 __attribute__((unused));
  uint64_t v31 __attribute__((unused));
  uint64_t v32 __attribute__((unused));
  void * v33 __attribute__((unused));
  void * v27 __attribute__((unused));
  int64_t v28 __attribute__((unused));
  uint64_t v29 __attribute__((unused));
  void * v34 __attribute__((unused));
  int64_t v35 __attribute__((unused));
  uint64_t v36 __attribute__((unused));
  int64_t v37 __attribute__((unused));
  int64_t v38 __attribute__((unused));
  int64_t v39 __attribute__((unused));
  bool v40 __attribute__((unused));
  void * v41 __attribute__((unused));
  int64_t v42 __attribute__((unused));
  uint64_t v43 __attribute__((unused));
  int64_t v44 __attribute__((unused));
  int64_t v49 __attribute__((unused));
  uint64_t v50 __attribute__((unused));
  int64_t v51 __attribute__((unused));
  uint64_t v52 __attribute__((unused));
  uint64_t v53 __attribute__((unused));
  bool v54 __attribute__((unused));
  void * v45 __attribute__((unused));
  int64_t v46 __attribute__((unused));
  uint64_t v47 __attribute__((unused));
  int64_t v48 __attribute__((unused));
  void * v55 __attribute__((unused));
  int64_t v56 __attribute__((unused));
  uint64_t v57 __attribute__((unused));
  int64_t v58 __attribute__((unused));
  uint64_t v59 __attribute__((unused));
  bool v60 __attribute__((unused));
  int64_t v67 __attribute__((unused));
  uint64_t v68 __attribute__((unused));
  uint64_t v69 __attribute__((unused));
  bool v70 __attribute__((unused));
  void * v61 __attribute__((unused));
  int64_t v62 __attribute__((unused));
  uint64_t v63 __attribute__((unused));
  int64_t v64 __attribute__((unused));
  uint64_t v65 __attribute__((unused));
  bool v66 __attribute__((unused));
  void * v71 __attribute__((unused));
  int64_t v72 __attribute__((unused));
  uint64_t v73 __attribute__((unused));
  int64_t v74 __attribute__((unused));
  uint64_t v75 __attribute__((unused));
  bool v76 __attribute__((unused));
  uint64_t v83 __attribute__((unused));
  bool v84 __attribute__((unused));
  void * v77 __attribute__((unused));
  int64_t v78 __attribute__((unused));
  uint64_t v79 __attribute__((unused));
  int64_t v80 __attribute__((unused));
  uint64_t v81 __attribute__((unused));
  bool v82 __attribute__((unused));
  void * v85 __attribute__((unused));
  int64_t v86 __attribute__((unused));
  uint64_t v87 __attribute__((unused));
  int64_t v88 __attribute__((unused));
  uint64_t v89 __attribute__((unused));
  uint64_t v95 __attribute__((unused));
  int64_t v96 __attribute__((unused));
  uint64_t v97 __attribute__((unused));
  uint64_t v98 __attribute__((unused));
  bool v99 __attribute__((unused));
  void * v90 __attribute__((unused));
  int64_t v91 __attribute__((unused));
  uint64_t v92 __attribute__((unused));
  int64_t v93 __attribute__((unused));
  uint64_t v94 __attribute__((unused));
  uint64_t v128 __attribute__((unused));
  bool v129 __attribute__((unused));
  void * v100 __attribute__((unused));
  int64_t v101 __attribute__((unused));
  uint64_t v102 __attribute__((unused));
  int64_t v103 __attribute__((unused));
  uint64_t v104 __attribute__((unused));
  void * v105 __attribute__((unused));
  int64_t v106 __attribute__((unused));
  uint64_t v107 __attribute__((unused));
  int64_t v108 __attribute__((unused));
  uint64_t v109 __attribute__((unused));
  uint64_t v110 __attribute__((unused));
  uint64_t v111 __attribute__((unused));
  bool v112 __attribute__((unused));
  void * v113 __attribute__((unused));
  int64_t v114 __attribute__((unused));
  uint64_t v115 __attribute__((unused));
  int64_t v116 __attribute__((unused));
  uint64_t v117 __attribute__((unused));
  void * v118 __attribute__((unused));
  int64_t v119 __attribute__((unused));
  uint64_t v120 __attribute__((unused));
  int64_t v121 __attribute__((unused));
  uint64_t v122 __attribute__((unused));
  void * v123 __attribute__((unused));
  int64_t v124 __attribute__((unused));
  uint64_t v125 __attribute__((unused));
  int64_t v126 __attribute__((unused));
  uint64_t v127 __attribute__((unused));
  void * v130 __attribute__((unused));
  int64_t v131 __attribute__((unused));
  uint64_t v132 __attribute__((unused));
  int64_t v133 __attribute__((unused));
  uint64_t v134 __attribute__((unused));
  int64_t v140 __attribute__((unused));
  uint64_t v141 __attribute__((unused));
  uint64_t v142 __attribute__((unused));
  void * v135 __attribute__((unused));
  int64_t v136 __attribute__((unused));
  uint64_t v137 __attribute__((unused));
  int64_t v138 __attribute__((unused));
  uint64_t v139 __attribute__((unused));
  void * v143 __attribute__((unused));
  int64_t v144 __attribute__((unused));
  uint64_t v145 __attribute__((unused));
  int64_t v146 __attribute__((unused));
  uint64_t v147 __attribute__((unused));
  void * v148 __attribute__((unused));
  int64_t v149 __attribute__((unused));
  uint64_t v150 __attribute__((unused));
  int64_t v151 __attribute__((unused));
  uint64_t v152 __attribute__((unused));
  uint64_t v153 __attribute__((unused));
  uint64_t v154 __attribute__((unused));
  uint64_t v155 __attribute__((unused));
  uint64_t v156 __attribute__((unused));
  uint64_t v157 __attribute__((unused));
  uint64_t v158 __attribute__((unused));
  void * v159 __attribute__((unused));
  v7 = (int64_t)UINT64_C(120);
  v8 = native_loadPointer(v5, v7);
  v9 = (int64_t)UINT64_C(1);
  v10 = program_readByte(v1, v9);
  v11 = slots_readValue(v6, v2, v10);
  v12 = (uint64_t)UINT64_C(0x7ffa000000000000);
  v13 = v11 == v12;
  if (v13) {
    {
      void * t1 = v8;
      int64_t t2 = v10;
      uint64_t t3 = v11;
      bool t4 = v13;
      v18 = t1;
      v19 = t2;
      v20 = t3;
      v21 = t4;
    }
    goto b3;
  }
  {
    void * t1 = v8;
    int64_t t2 = v10;
    uint64_t t3 = v11;
    bool t4 = v13;
    v14 = t1;
    v15 = t2;
    v16 = t3;
    v17 = t4;
  }
  goto b2;
b2:;
  v22 = (uint64_t)UINT64_C(0x7ff9000000000000);
  v23 = v16 == v22;
  {
    void * t1 = v14;
    int64_t t2 = v15;
    uint64_t t3 = v16;
    bool t4 = v23;
    v18 = t1;
    v19 = t2;
    v20 = t3;
    v21 = t4;
  }
  goto b3;
b3:;
  if (v21) {
    {
      void * t1 = v18;
      int64_t t2 = v19;
      uint64_t t3 = v20;
      v24 = t1;
      v25 = t2;
      v26 = t3;
    }
    goto b4;
  }
  {
    void * t1 = v18;
    int64_t t2 = v19;
    uint64_t t3 = v20;
    v27 = t1;
    v28 = t2;
    v29 = t3;
  }
  goto b5;
b4:;
  v30 = (uint64_t)(uintptr_t)v1;
  v31 = (uint64_t)UINT64_C(16);
  v32 = v30 + v31;
  v33 = (void *)(uintptr_t)v32;
  NUPP_MUSTTAIL return NUPP_DISPATCH(v33, v2, v3, v4, v5, v6);
b5:;
  {
    void * t1 = v27;
    int64_t t2 = v28;
    uint64_t t3 = v29;
    v34 = t1;
    v35 = t2;
    v36 = t3;
  }
  goto b6;
b6:;
  v37 = (int64_t)UINT64_C(4);
  v38 = program_readSigned32(v1, v37);
  v39 = (int64_t)UINT64_C(0);
  v40 = v38 < v39;
  if (v40) {
    {
      void * t1 = v34;
      int64_t t2 = v35;
      uint64_t t3 = v36;
      int64_t t4 = v38;
      v41 = t1;
      v42 = t2;
      v43 = t3;
      v44 = t4;
    }
    goto b7;
  }
  {
    void * t1 = v34;
    int64_t t2 = v35;
    uint64_t t3 = v36;
    int64_t t4 = v38;
    v45 = t1;
    v46 = t2;
    v47 = t3;
    v48 = t4;
  }
  goto b8;
b7:;
  v49 = (int64_t)UINT64_C(0);
  v50 = native_load64(v5, v49);
  v51 = (int64_t)UINT64_C(16);
  v52 = native_load64(v5, v51);
  v53 = (uint64_t)UINT64_C(0);
  v54 = v52 != v53;
  if (v54) {
    {
      void * t1 = v41;
      int64_t t2 = v42;
      uint64_t t3 = v43;
      int64_t t4 = v44;
      uint64_t t5 = v50;
      bool t6 = v54;
      v61 = t1;
      v62 = t2;
      v63 = t3;
      v64 = t4;
      v65 = t5;
      v66 = t6;
    }
    goto b10;
  }
  {
    void * t1 = v41;
    int64_t t2 = v42;
    uint64_t t3 = v43;
    int64_t t4 = v44;
    uint64_t t5 = v50;
    bool t6 = v54;
    v55 = t1;
    v56 = t2;
    v57 = t3;
    v58 = t4;
    v59 = t5;
    v60 = t6;
  }
  goto b9;
b8:;
  {
    void * t1 = v45;
    int64_t t2 = v46;
    uint64_t t3 = v47;
    int64_t t4 = v48;
    v148 = t1;
    v149 = t2;
    v150 = t3;
    v151 = t4;
  }
  goto b23;
b9:;
  v67 = (int64_t)UINT64_C(8);
  v68 = native_load64(v5, v67);
  v69 = (uint64_t)UINT64_C(0);
  v70 = v68 != v69;
  {
    void * t1 = v55;
    int64_t t2 = v56;
    uint64_t t3 = v57;
    int64_t t4 = v58;
    uint64_t t5 = v59;
    bool t6 = v70;
    v61 = t1;
    v62 = t2;
    v63 = t3;
    v64 = t4;
    v65 = t5;
    v66 = t6;
  }
  goto b10;
b10:;
  if (v66) {
    {
      void * t1 = v61;
      int64_t t2 = v62;
      uint64_t t3 = v63;
      int64_t t4 = v64;
      uint64_t t5 = v65;
      bool t6 = v66;
      v77 = t1;
      v78 = t2;
      v79 = t3;
      v80 = t4;
      v81 = t5;
      v82 = t6;
    }
    goto b12;
  }
  {
    void * t1 = v61;
    int64_t t2 = v62;
    uint64_t t3 = v63;
    int64_t t4 = v64;
    uint64_t t5 = v65;
    bool t6 = v66;
    v71 = t1;
    v72 = t2;
    v73 = t3;
    v74 = t4;
    v75 = t5;
    v76 = t6;
  }
  goto b11;
b11:;
  v83 = (uint64_t)UINT64_C(0);
  v84 = v75 == v83;
  {
    void * t1 = v71;
    int64_t t2 = v72;
    uint64_t t3 = v73;
    int64_t t4 = v74;
    uint64_t t5 = v75;
    bool t6 = v84;
    v77 = t1;
    v78 = t2;
    v79 = t3;
    v80 = t4;
    v81 = t5;
    v82 = t6;
  }
  goto b12;
b12:;
  if (v82) {
    {
      void * t1 = v77;
      int64_t t2 = v78;
      uint64_t t3 = v79;
      int64_t t4 = v80;
      uint64_t t5 = v81;
      v85 = t1;
      v86 = t2;
      v87 = t3;
      v88 = t4;
      v89 = t5;
    }
    goto b13;
  }
  {
    void * t1 = v77;
    int64_t t2 = v78;
    uint64_t t3 = v79;
    int64_t t4 = v80;
    uint64_t t5 = v81;
    v90 = t1;
    v91 = t2;
    v92 = t3;
    v93 = t4;
    v94 = t5;
  }
  goto b14;
b13:;
  v95 = guestops_charge(v5, v6, v1, v85);
  v96 = (int64_t)UINT64_C(8);
  v97 = native_load64(v85, v96);
  v98 = (uint64_t)UINT64_C(0);
  v99 = v97 == v98;
  if (v99) {
    {
      void * t1 = v85;
      int64_t t2 = v86;
      uint64_t t3 = v87;
      int64_t t4 = v88;
      uint64_t t5 = v89;
      uint64_t t6 = v95;
      v105 = t1;
      v106 = t2;
      v107 = t3;
      v108 = t4;
      v109 = t5;
      v110 = t6;
    }
    goto b16;
  }
  {
    void * t1 = v85;
    int64_t t2 = v86;
    uint64_t t3 = v87;
    int64_t t4 = v88;
    uint64_t t5 = v89;
    v100 = t1;
    v101 = t2;
    v102 = t3;
    v103 = t4;
    v104 = t5;
  }
  goto b15;
b14:;
  v128 = (uint64_t)UINT64_C(0xffffffffffffffff);
  v129 = v94 != v128;
  if (v129) {
    {
      void * t1 = v90;
      int64_t t2 = v91;
      uint64_t t3 = v92;
      int64_t t4 = v93;
      uint64_t t5 = v94;
      v130 = t1;
      v131 = t2;
      v132 = t3;
      v133 = t4;
      v134 = t5;
    }
    goto b20;
  }
  {
    void * t1 = v90;
    int64_t t2 = v91;
    uint64_t t3 = v92;
    int64_t t4 = v93;
    uint64_t t5 = v94;
    v135 = t1;
    v136 = t2;
    v137 = t3;
    v138 = t4;
    v139 = t5;
  }
  goto b21;
b15:;
  return 0;
b16:;
  v111 = (uint64_t)UINT64_C(1);
  v112 = v110 != v111;
  if (v112) {
    {
      void * t1 = v105;
      int64_t t2 = v106;
      uint64_t t3 = v107;
      int64_t t4 = v108;
      uint64_t t5 = v109;
      v113 = t1;
      v114 = t2;
      v115 = t3;
      v116 = t4;
      v117 = t5;
    }
    goto b17;
  }
  {
    void * t1 = v105;
    int64_t t2 = v106;
    uint64_t t3 = v107;
    int64_t t4 = v108;
    uint64_t t5 = v109;
    v118 = t1;
    v119 = t2;
    v120 = t3;
    v121 = t4;
    v122 = t5;
  }
  goto b18;
b17:;
  return 0;
b18:;
  {
    void * t1 = v118;
    int64_t t2 = v119;
    uint64_t t3 = v120;
    int64_t t4 = v121;
    uint64_t t5 = v122;
    v123 = t1;
    v124 = t2;
    v125 = t3;
    v126 = t4;
    v127 = t5;
  }
  goto b19;
b19:;
  {
    void * t1 = v123;
    int64_t t2 = v124;
    uint64_t t3 = v125;
    int64_t t4 = v126;
    uint64_t t5 = v127;
    v143 = t1;
    v144 = t2;
    v145 = t3;
    v146 = t4;
    v147 = t5;
  }
  goto b22;
b20:;
  v140 = (int64_t)UINT64_C(0);
  v141 = (uint64_t)UINT64_C(1);
  v142 = v134 - v141;
  native_store64(v5, v140, v142);
  {
    void * t1 = v130;
    int64_t t2 = v131;
    uint64_t t3 = v132;
    int64_t t4 = v133;
    uint64_t t5 = v134;
    v143 = t1;
    v144 = t2;
    v145 = t3;
    v146 = t4;
    v147 = t5;
  }
  goto b22;
b21:;
  {
    void * t1 = v135;
    int64_t t2 = v136;
    uint64_t t3 = v137;
    int64_t t4 = v138;
    uint64_t t5 = v139;
    v143 = t1;
    v144 = t2;
    v145 = t3;
    v146 = t4;
    v147 = t5;
  }
  goto b22;
b22:;
  {
    void * t1 = v143;
    int64_t t2 = v144;
    uint64_t t3 = v145;
    int64_t t4 = v146;
    v148 = t1;
    v149 = t2;
    v150 = t3;
    v151 = t4;
  }
  goto b23;
b23:;
  v152 = (uint64_t)(uintptr_t)v1;
  v153 = (uint64_t)UINT64_C(16);
  v154 = v152 + v153;
  v155 = (uint64_t)v151;
  v156 = (uint64_t)UINT64_C(4);
  v157 = (uint64_t)((uint64_t)v156 >= 64 ? 0 : (uint64_t)v155 << v156);
  v158 = v154 + v157;
  v159 = (void *)(uintptr_t)v158;
  NUPP_MUSTTAIL return NUPP_DISPATCH(v159, v2, v3, v4, v5, v6);
}
]],
    },
    JmpIfNot = {
        exact = [[
block 1()
  v1:int64 = NativeConstant(120)
  v2:voidptr = NativeLoad(p5, v1, {voidptr,nil})
  v3:int64 = NativeConstant(1)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:uint64 = FrameSlotRead(p6, p2, v4, {uint64,v})
  v6:uint64 = NativeConstant(9221683186994511872)
  v7:boolean = NativeICmp(v5, v6, ~=)
  branch v7 ->2(v2, v4, v5, v7) ->3(v2, v4, v5, v7)
block 2(v8:voidptr, v9:int64, v10:uint64, v11:boolean)
  v12:uint64 = NativeConstant(9221401712017801216)
  v13:boolean = NativeICmp(v10, v12, ~=)
  jump ->3(v8, v9, v10, v13)
block 3(v14:voidptr, v15:int64, v16:uint64, v17:boolean)
  branch v17 ->4(v14, v15, v16) ->5(v14, v15, v16)
block 4(v18:voidptr, v19:int64, v20:uint64)
  v21:uint64 = NativeAddress(p1)
  v22:uint64 = NativeConstant(16)
  v23:uint64 = IAdd(v21, v22)
  v24:voidptr = NativePointer(v23)
  dispatch v24 p2 p3 p4 p5 p6
block 5(v25:voidptr, v26:int64, v27:uint64)
  jump ->6(v25, v26, v27)
block 6(v28:voidptr, v29:int64, v30:uint64)
  v31:int64 = NativeConstant(4)
  v32:int64 = ProgramLoad(p1, v31, {int32,int64})
  v33:int64 = NativeConstant(0)
  v34:boolean = NativeICmp(v32, v33, <)
  branch v34 ->7(v28, v29, v30, v32) ->23(v28, v29, v30, v32)
block 7(v35:voidptr, v36:int64, v37:uint64, v38:int64)
  v39:int64 = NativeConstant(0)
  v40:uint64 = NativeLoad(p5, v39, {uint64,nil})
  v41:int64 = NativeConstant(16)
  v42:uint64 = NativeLoad(p5, v41, {uint64,nil})
  v43:uint64 = NativeConstant(0)
  v44:boolean = NativeICmp(v42, v43, ~=)
  branch v44 ->8(v35, v36, v37, v38, v40, v44) ->22(v35, v36, v37, v38, v40, v44)
block 8(v45:voidptr, v46:int64, v47:uint64, v48:int64, v49:uint64, v50:boolean)
  branch v50 ->9(v45, v46, v47, v48, v49, v50) ->21(v45, v46, v47, v48, v49, v50)
block 9(v51:voidptr, v52:int64, v53:uint64, v54:int64, v55:uint64, v56:boolean)
  branch v56 ->10(v51, v52, v53, v54, v55) ->18(v51, v52, v53, v54, v55)
block 10(v57:voidptr, v58:int64, v59:uint64, v60:int64, v61:uint64)
  v62:uint64 = NativeLeafCall({nil,uint64}, p5, p6, p1, v57)
  v63:int64 = NativeConstant(8)
  v64:uint64 = NativeLoad(v57, v63, {uint64,nil})
  v65:uint64 = NativeConstant(0)
  v66:boolean = NativeICmp(v64, v65, ==)
  branch v66 ->11(v57, v58, v59, v60, v61, v62) ->17(v57, v58, v59, v60, v61)
block 11(v67:voidptr, v68:int64, v69:uint64, v70:int64, v71:uint64, v72:uint64)
  v73:uint64 = NativeConstant(1)
  v74:boolean = NativeICmp(v72, v73, ~=)
  branch v74 ->12(v67, v68, v69, v70, v71) ->13(v67, v68, v69, v70, v71)
block 12(v75:voidptr, v76:int64, v77:uint64, v78:int64, v79:uint64)
  nativeFail
block 13(v80:voidptr, v81:int64, v82:uint64, v83:int64, v84:uint64)
  jump ->14(v80, v81, v82, v83, v84)
block 14(v85:voidptr, v86:int64, v87:uint64, v88:int64, v89:uint64)
  jump ->15(v85, v86, v87, v88, v89)
block 15(v90:voidptr, v91:int64, v92:uint64, v93:int64, v94:uint64)
  jump ->16(v90, v91, v92, v93)
block 16(v95:voidptr, v96:int64, v97:uint64, v98:int64)
  v99:uint64 = NativeAddress(p1)
  v100:uint64 = NativeConstant(16)
  v101:uint64 = IAdd(v99, v100)
  v102:uint64 = NativeWordCast(v98)
  v103:uint64 = NativeConstant(4)
  v104:uint64 = IShl(v102, v103)
  v105:uint64 = IAdd(v101, v104)
  v106:voidptr = NativePointer(v105)
  dispatch v106 p2 p3 p4 p5 p6
block 17(v107:voidptr, v108:int64, v109:uint64, v110:int64, v111:uint64)
  nativeFail
block 18(v112:voidptr, v113:int64, v114:uint64, v115:int64, v116:uint64)
  v117:uint64 = NativeConstant(-1)
  v118:boolean = NativeICmp(v116, v117, ~=)
  branch v118 ->19(v112, v113, v114, v115, v116) ->20(v112, v113, v114, v115, v116)
block 19(v119:voidptr, v120:int64, v121:uint64, v122:int64, v123:uint64)
  v124:int64 = NativeConstant(0)
  v125:uint64 = NativeConstant(1)
  v126:uint64 = ISub(v123, v125)
  NativeStore(p5, v124, v126, {uint64,nil})
  jump ->15(v119, v120, v121, v122, v123)
block 20(v127:voidptr, v128:int64, v129:uint64, v130:int64, v131:uint64)
  jump ->15(v127, v128, v129, v130, v131)
block 21(v132:voidptr, v133:int64, v134:uint64, v135:int64, v136:uint64, v137:boolean)
  v138:uint64 = NativeConstant(0)
  v139:boolean = NativeICmp(v136, v138, ==)
  jump ->9(v132, v133, v134, v135, v136, v139)
block 22(v140:voidptr, v141:int64, v142:uint64, v143:int64, v144:uint64, v145:boolean)
  v146:int64 = NativeConstant(8)
  v147:uint64 = NativeLoad(p5, v146, {uint64,nil})
  v148:uint64 = NativeConstant(0)
  v149:boolean = NativeICmp(v147, v148, ~=)
  jump ->8(v140, v141, v142, v143, v144, v149)
block 23(v150:voidptr, v151:int64, v152:uint64, v153:int64)
  jump ->16(v150, v151, v152, v153)]],
        shape = [[
block 1
  v1:int64 = NativeConstant(120)
  v2:voidptr = NativeLoad(p5, v1, {voidptr,nil})
  v3:int64 = NativeConstant(1)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:uint64 = FrameSlotRead(p6, p2, v4, {uint64,v})
  v6:uint64 = NativeConstant(9221683186994511872)
  v7:boolean = NativeICmp(v5, v6, ~=)
  branch v7 ->2 ->3
block 2
  v8:uint64 = NativeConstant(9221401712017801216)
  v10:boolean = NativeICmp(v9, v8, ~=)
  jump ->3
block 3
  branch v13 ->4 ->5
block 4
  v17:uint64 = NativeAddress(p1)
  v18:uint64 = NativeConstant(16)
  v19:uint64 = IAdd(v17, v18)
  v20:voidptr = NativePointer(v19)
  dispatch v20 p2 p3 p4 p5 p6
block 5
  jump ->6
block 6
  v24:int64 = NativeConstant(4)
  v25:int64 = ProgramLoad(p1, v24, {int32,int64})
  v26:int64 = NativeConstant(0)
  v27:boolean = NativeICmp(v25, v26, <)
  branch v27 ->7 ->23
block 7
  v31:int64 = NativeConstant(0)
  v32:uint64 = NativeLoad(p5, v31, {uint64,nil})
  v33:int64 = NativeConstant(16)
  v34:uint64 = NativeLoad(p5, v33, {uint64,nil})
  v35:uint64 = NativeConstant(0)
  v36:boolean = NativeICmp(v34, v35, ~=)
  branch v36 ->8 ->22
block 8
  branch v41 ->9 ->21
block 9
  branch v47 ->10 ->18
block 10
  v54:uint64 = NativeLeafCall({nil,uint64}, p5, p6, p1, v53)
  v55:int64 = NativeConstant(8)
  v56:uint64 = NativeLoad(v53, v55, {uint64,nil})
  v57:uint64 = NativeConstant(0)
  v58:boolean = NativeICmp(v56, v57, ==)
  branch v58 ->11 ->17
block 11
  v63:uint64 = NativeConstant(1)
  v65:boolean = NativeICmp(v64, v63, ~=)
  branch v65 ->12 ->13
block 12
  nativeFail
block 13
  jump ->14
block 14
  jump ->15
block 15
  jump ->16
block 16
  v85:uint64 = NativeAddress(p1)
  v86:uint64 = NativeConstant(16)
  v87:uint64 = IAdd(v85, v86)
  v89:uint64 = NativeWordCast(v88)
  v90:uint64 = NativeConstant(4)
  v91:uint64 = IShl(v89, v90)
  v92:uint64 = IAdd(v87, v91)
  v93:voidptr = NativePointer(v92)
  dispatch v93 p2 p3 p4 p5 p6
block 17
  nativeFail
block 18
  v94:uint64 = NativeConstant(-1)
  v96:boolean = NativeICmp(v95, v94, ~=)
  branch v96 ->19 ->20
block 19
  v101:int64 = NativeConstant(0)
  v102:uint64 = NativeConstant(1)
  v104:uint64 = ISub(v103, v102)
  NativeStore(p5, v101, v104, {uint64,nil})
  jump ->15
block 20
  jump ->15
block 21
  v114:uint64 = NativeConstant(0)
  v116:boolean = NativeICmp(v115, v114, ==)
  jump ->9
block 22
  v121:int64 = NativeConstant(8)
  v122:uint64 = NativeLoad(p5, v121, {uint64,nil})
  v123:uint64 = NativeConstant(0)
  v124:boolean = NativeICmp(v122, v123, ~=)
  jump ->8
block 23
  jump ->16]],
        carried = 104,
        calls = {
            {"nupp.runtime.core.guestops.charge", [[
{}]]},
        },
        c = [[
uint64_t guestops_charge (void *, void *, void *, void *);
NUPP_HANDLER uint64_t shipped_JmpIfNot (void *v1, void *v2, void *v3, void *v4, void *v5, void *v6) {
  (void)v1;
  (void)v2;
  (void)v3;
  (void)v4;
  (void)v5;
  (void)v6;
  int64_t v7 __attribute__((unused));
  void * v8 __attribute__((unused));
  int64_t v9 __attribute__((unused));
  int64_t v10 __attribute__((unused));
  uint64_t v11 __attribute__((unused));
  uint64_t v12 __attribute__((unused));
  bool v13 __attribute__((unused));
  void * v14 __attribute__((unused));
  int64_t v15 __attribute__((unused));
  uint64_t v16 __attribute__((unused));
  bool v17 __attribute__((unused));
  uint64_t v22 __attribute__((unused));
  bool v23 __attribute__((unused));
  void * v18 __attribute__((unused));
  int64_t v19 __attribute__((unused));
  uint64_t v20 __attribute__((unused));
  bool v21 __attribute__((unused));
  void * v24 __attribute__((unused));
  int64_t v25 __attribute__((unused));
  uint64_t v26 __attribute__((unused));
  uint64_t v30 __attribute__((unused));
  uint64_t v31 __attribute__((unused));
  uint64_t v32 __attribute__((unused));
  void * v33 __attribute__((unused));
  void * v27 __attribute__((unused));
  int64_t v28 __attribute__((unused));
  uint64_t v29 __attribute__((unused));
  void * v34 __attribute__((unused));
  int64_t v35 __attribute__((unused));
  uint64_t v36 __attribute__((unused));
  int64_t v37 __attribute__((unused));
  int64_t v38 __attribute__((unused));
  int64_t v39 __attribute__((unused));
  bool v40 __attribute__((unused));
  void * v41 __attribute__((unused));
  int64_t v42 __attribute__((unused));
  uint64_t v43 __attribute__((unused));
  int64_t v44 __attribute__((unused));
  int64_t v49 __attribute__((unused));
  uint64_t v50 __attribute__((unused));
  int64_t v51 __attribute__((unused));
  uint64_t v52 __attribute__((unused));
  uint64_t v53 __attribute__((unused));
  bool v54 __attribute__((unused));
  void * v45 __attribute__((unused));
  int64_t v46 __attribute__((unused));
  uint64_t v47 __attribute__((unused));
  int64_t v48 __attribute__((unused));
  void * v55 __attribute__((unused));
  int64_t v56 __attribute__((unused));
  uint64_t v57 __attribute__((unused));
  int64_t v58 __attribute__((unused));
  uint64_t v59 __attribute__((unused));
  bool v60 __attribute__((unused));
  int64_t v67 __attribute__((unused));
  uint64_t v68 __attribute__((unused));
  uint64_t v69 __attribute__((unused));
  bool v70 __attribute__((unused));
  void * v61 __attribute__((unused));
  int64_t v62 __attribute__((unused));
  uint64_t v63 __attribute__((unused));
  int64_t v64 __attribute__((unused));
  uint64_t v65 __attribute__((unused));
  bool v66 __attribute__((unused));
  void * v71 __attribute__((unused));
  int64_t v72 __attribute__((unused));
  uint64_t v73 __attribute__((unused));
  int64_t v74 __attribute__((unused));
  uint64_t v75 __attribute__((unused));
  bool v76 __attribute__((unused));
  uint64_t v83 __attribute__((unused));
  bool v84 __attribute__((unused));
  void * v77 __attribute__((unused));
  int64_t v78 __attribute__((unused));
  uint64_t v79 __attribute__((unused));
  int64_t v80 __attribute__((unused));
  uint64_t v81 __attribute__((unused));
  bool v82 __attribute__((unused));
  void * v85 __attribute__((unused));
  int64_t v86 __attribute__((unused));
  uint64_t v87 __attribute__((unused));
  int64_t v88 __attribute__((unused));
  uint64_t v89 __attribute__((unused));
  uint64_t v95 __attribute__((unused));
  int64_t v96 __attribute__((unused));
  uint64_t v97 __attribute__((unused));
  uint64_t v98 __attribute__((unused));
  bool v99 __attribute__((unused));
  void * v90 __attribute__((unused));
  int64_t v91 __attribute__((unused));
  uint64_t v92 __attribute__((unused));
  int64_t v93 __attribute__((unused));
  uint64_t v94 __attribute__((unused));
  uint64_t v128 __attribute__((unused));
  bool v129 __attribute__((unused));
  void * v100 __attribute__((unused));
  int64_t v101 __attribute__((unused));
  uint64_t v102 __attribute__((unused));
  int64_t v103 __attribute__((unused));
  uint64_t v104 __attribute__((unused));
  void * v105 __attribute__((unused));
  int64_t v106 __attribute__((unused));
  uint64_t v107 __attribute__((unused));
  int64_t v108 __attribute__((unused));
  uint64_t v109 __attribute__((unused));
  uint64_t v110 __attribute__((unused));
  uint64_t v111 __attribute__((unused));
  bool v112 __attribute__((unused));
  void * v113 __attribute__((unused));
  int64_t v114 __attribute__((unused));
  uint64_t v115 __attribute__((unused));
  int64_t v116 __attribute__((unused));
  uint64_t v117 __attribute__((unused));
  void * v118 __attribute__((unused));
  int64_t v119 __attribute__((unused));
  uint64_t v120 __attribute__((unused));
  int64_t v121 __attribute__((unused));
  uint64_t v122 __attribute__((unused));
  void * v123 __attribute__((unused));
  int64_t v124 __attribute__((unused));
  uint64_t v125 __attribute__((unused));
  int64_t v126 __attribute__((unused));
  uint64_t v127 __attribute__((unused));
  void * v130 __attribute__((unused));
  int64_t v131 __attribute__((unused));
  uint64_t v132 __attribute__((unused));
  int64_t v133 __attribute__((unused));
  uint64_t v134 __attribute__((unused));
  int64_t v140 __attribute__((unused));
  uint64_t v141 __attribute__((unused));
  uint64_t v142 __attribute__((unused));
  void * v135 __attribute__((unused));
  int64_t v136 __attribute__((unused));
  uint64_t v137 __attribute__((unused));
  int64_t v138 __attribute__((unused));
  uint64_t v139 __attribute__((unused));
  void * v143 __attribute__((unused));
  int64_t v144 __attribute__((unused));
  uint64_t v145 __attribute__((unused));
  int64_t v146 __attribute__((unused));
  uint64_t v147 __attribute__((unused));
  void * v148 __attribute__((unused));
  int64_t v149 __attribute__((unused));
  uint64_t v150 __attribute__((unused));
  int64_t v151 __attribute__((unused));
  uint64_t v152 __attribute__((unused));
  uint64_t v153 __attribute__((unused));
  uint64_t v154 __attribute__((unused));
  uint64_t v155 __attribute__((unused));
  uint64_t v156 __attribute__((unused));
  uint64_t v157 __attribute__((unused));
  uint64_t v158 __attribute__((unused));
  void * v159 __attribute__((unused));
  v7 = (int64_t)UINT64_C(120);
  v8 = native_loadPointer(v5, v7);
  v9 = (int64_t)UINT64_C(1);
  v10 = program_readByte(v1, v9);
  v11 = slots_readValue(v6, v2, v10);
  v12 = (uint64_t)UINT64_C(0x7ffa000000000000);
  v13 = v11 != v12;
  if (v13) {
    {
      void * t1 = v8;
      int64_t t2 = v10;
      uint64_t t3 = v11;
      bool t4 = v13;
      v14 = t1;
      v15 = t2;
      v16 = t3;
      v17 = t4;
    }
    goto b2;
  }
  {
    void * t1 = v8;
    int64_t t2 = v10;
    uint64_t t3 = v11;
    bool t4 = v13;
    v18 = t1;
    v19 = t2;
    v20 = t3;
    v21 = t4;
  }
  goto b3;
b2:;
  v22 = (uint64_t)UINT64_C(0x7ff9000000000000);
  v23 = v16 != v22;
  {
    void * t1 = v14;
    int64_t t2 = v15;
    uint64_t t3 = v16;
    bool t4 = v23;
    v18 = t1;
    v19 = t2;
    v20 = t3;
    v21 = t4;
  }
  goto b3;
b3:;
  if (v21) {
    {
      void * t1 = v18;
      int64_t t2 = v19;
      uint64_t t3 = v20;
      v24 = t1;
      v25 = t2;
      v26 = t3;
    }
    goto b4;
  }
  {
    void * t1 = v18;
    int64_t t2 = v19;
    uint64_t t3 = v20;
    v27 = t1;
    v28 = t2;
    v29 = t3;
  }
  goto b5;
b4:;
  v30 = (uint64_t)(uintptr_t)v1;
  v31 = (uint64_t)UINT64_C(16);
  v32 = v30 + v31;
  v33 = (void *)(uintptr_t)v32;
  NUPP_MUSTTAIL return NUPP_DISPATCH(v33, v2, v3, v4, v5, v6);
b5:;
  {
    void * t1 = v27;
    int64_t t2 = v28;
    uint64_t t3 = v29;
    v34 = t1;
    v35 = t2;
    v36 = t3;
  }
  goto b6;
b6:;
  v37 = (int64_t)UINT64_C(4);
  v38 = program_readSigned32(v1, v37);
  v39 = (int64_t)UINT64_C(0);
  v40 = v38 < v39;
  if (v40) {
    {
      void * t1 = v34;
      int64_t t2 = v35;
      uint64_t t3 = v36;
      int64_t t4 = v38;
      v41 = t1;
      v42 = t2;
      v43 = t3;
      v44 = t4;
    }
    goto b7;
  }
  {
    void * t1 = v34;
    int64_t t2 = v35;
    uint64_t t3 = v36;
    int64_t t4 = v38;
    v45 = t1;
    v46 = t2;
    v47 = t3;
    v48 = t4;
  }
  goto b8;
b7:;
  v49 = (int64_t)UINT64_C(0);
  v50 = native_load64(v5, v49);
  v51 = (int64_t)UINT64_C(16);
  v52 = native_load64(v5, v51);
  v53 = (uint64_t)UINT64_C(0);
  v54 = v52 != v53;
  if (v54) {
    {
      void * t1 = v41;
      int64_t t2 = v42;
      uint64_t t3 = v43;
      int64_t t4 = v44;
      uint64_t t5 = v50;
      bool t6 = v54;
      v61 = t1;
      v62 = t2;
      v63 = t3;
      v64 = t4;
      v65 = t5;
      v66 = t6;
    }
    goto b10;
  }
  {
    void * t1 = v41;
    int64_t t2 = v42;
    uint64_t t3 = v43;
    int64_t t4 = v44;
    uint64_t t5 = v50;
    bool t6 = v54;
    v55 = t1;
    v56 = t2;
    v57 = t3;
    v58 = t4;
    v59 = t5;
    v60 = t6;
  }
  goto b9;
b8:;
  {
    void * t1 = v45;
    int64_t t2 = v46;
    uint64_t t3 = v47;
    int64_t t4 = v48;
    v148 = t1;
    v149 = t2;
    v150 = t3;
    v151 = t4;
  }
  goto b23;
b9:;
  v67 = (int64_t)UINT64_C(8);
  v68 = native_load64(v5, v67);
  v69 = (uint64_t)UINT64_C(0);
  v70 = v68 != v69;
  {
    void * t1 = v55;
    int64_t t2 = v56;
    uint64_t t3 = v57;
    int64_t t4 = v58;
    uint64_t t5 = v59;
    bool t6 = v70;
    v61 = t1;
    v62 = t2;
    v63 = t3;
    v64 = t4;
    v65 = t5;
    v66 = t6;
  }
  goto b10;
b10:;
  if (v66) {
    {
      void * t1 = v61;
      int64_t t2 = v62;
      uint64_t t3 = v63;
      int64_t t4 = v64;
      uint64_t t5 = v65;
      bool t6 = v66;
      v77 = t1;
      v78 = t2;
      v79 = t3;
      v80 = t4;
      v81 = t5;
      v82 = t6;
    }
    goto b12;
  }
  {
    void * t1 = v61;
    int64_t t2 = v62;
    uint64_t t3 = v63;
    int64_t t4 = v64;
    uint64_t t5 = v65;
    bool t6 = v66;
    v71 = t1;
    v72 = t2;
    v73 = t3;
    v74 = t4;
    v75 = t5;
    v76 = t6;
  }
  goto b11;
b11:;
  v83 = (uint64_t)UINT64_C(0);
  v84 = v75 == v83;
  {
    void * t1 = v71;
    int64_t t2 = v72;
    uint64_t t3 = v73;
    int64_t t4 = v74;
    uint64_t t5 = v75;
    bool t6 = v84;
    v77 = t1;
    v78 = t2;
    v79 = t3;
    v80 = t4;
    v81 = t5;
    v82 = t6;
  }
  goto b12;
b12:;
  if (v82) {
    {
      void * t1 = v77;
      int64_t t2 = v78;
      uint64_t t3 = v79;
      int64_t t4 = v80;
      uint64_t t5 = v81;
      v85 = t1;
      v86 = t2;
      v87 = t3;
      v88 = t4;
      v89 = t5;
    }
    goto b13;
  }
  {
    void * t1 = v77;
    int64_t t2 = v78;
    uint64_t t3 = v79;
    int64_t t4 = v80;
    uint64_t t5 = v81;
    v90 = t1;
    v91 = t2;
    v92 = t3;
    v93 = t4;
    v94 = t5;
  }
  goto b14;
b13:;
  v95 = guestops_charge(v5, v6, v1, v85);
  v96 = (int64_t)UINT64_C(8);
  v97 = native_load64(v85, v96);
  v98 = (uint64_t)UINT64_C(0);
  v99 = v97 == v98;
  if (v99) {
    {
      void * t1 = v85;
      int64_t t2 = v86;
      uint64_t t3 = v87;
      int64_t t4 = v88;
      uint64_t t5 = v89;
      uint64_t t6 = v95;
      v105 = t1;
      v106 = t2;
      v107 = t3;
      v108 = t4;
      v109 = t5;
      v110 = t6;
    }
    goto b16;
  }
  {
    void * t1 = v85;
    int64_t t2 = v86;
    uint64_t t3 = v87;
    int64_t t4 = v88;
    uint64_t t5 = v89;
    v100 = t1;
    v101 = t2;
    v102 = t3;
    v103 = t4;
    v104 = t5;
  }
  goto b15;
b14:;
  v128 = (uint64_t)UINT64_C(0xffffffffffffffff);
  v129 = v94 != v128;
  if (v129) {
    {
      void * t1 = v90;
      int64_t t2 = v91;
      uint64_t t3 = v92;
      int64_t t4 = v93;
      uint64_t t5 = v94;
      v130 = t1;
      v131 = t2;
      v132 = t3;
      v133 = t4;
      v134 = t5;
    }
    goto b20;
  }
  {
    void * t1 = v90;
    int64_t t2 = v91;
    uint64_t t3 = v92;
    int64_t t4 = v93;
    uint64_t t5 = v94;
    v135 = t1;
    v136 = t2;
    v137 = t3;
    v138 = t4;
    v139 = t5;
  }
  goto b21;
b15:;
  return 0;
b16:;
  v111 = (uint64_t)UINT64_C(1);
  v112 = v110 != v111;
  if (v112) {
    {
      void * t1 = v105;
      int64_t t2 = v106;
      uint64_t t3 = v107;
      int64_t t4 = v108;
      uint64_t t5 = v109;
      v113 = t1;
      v114 = t2;
      v115 = t3;
      v116 = t4;
      v117 = t5;
    }
    goto b17;
  }
  {
    void * t1 = v105;
    int64_t t2 = v106;
    uint64_t t3 = v107;
    int64_t t4 = v108;
    uint64_t t5 = v109;
    v118 = t1;
    v119 = t2;
    v120 = t3;
    v121 = t4;
    v122 = t5;
  }
  goto b18;
b17:;
  return 0;
b18:;
  {
    void * t1 = v118;
    int64_t t2 = v119;
    uint64_t t3 = v120;
    int64_t t4 = v121;
    uint64_t t5 = v122;
    v123 = t1;
    v124 = t2;
    v125 = t3;
    v126 = t4;
    v127 = t5;
  }
  goto b19;
b19:;
  {
    void * t1 = v123;
    int64_t t2 = v124;
    uint64_t t3 = v125;
    int64_t t4 = v126;
    uint64_t t5 = v127;
    v143 = t1;
    v144 = t2;
    v145 = t3;
    v146 = t4;
    v147 = t5;
  }
  goto b22;
b20:;
  v140 = (int64_t)UINT64_C(0);
  v141 = (uint64_t)UINT64_C(1);
  v142 = v134 - v141;
  native_store64(v5, v140, v142);
  {
    void * t1 = v130;
    int64_t t2 = v131;
    uint64_t t3 = v132;
    int64_t t4 = v133;
    uint64_t t5 = v134;
    v143 = t1;
    v144 = t2;
    v145 = t3;
    v146 = t4;
    v147 = t5;
  }
  goto b22;
b21:;
  {
    void * t1 = v135;
    int64_t t2 = v136;
    uint64_t t3 = v137;
    int64_t t4 = v138;
    uint64_t t5 = v139;
    v143 = t1;
    v144 = t2;
    v145 = t3;
    v146 = t4;
    v147 = t5;
  }
  goto b22;
b22:;
  {
    void * t1 = v143;
    int64_t t2 = v144;
    uint64_t t3 = v145;
    int64_t t4 = v146;
    v148 = t1;
    v149 = t2;
    v150 = t3;
    v151 = t4;
  }
  goto b23;
b23:;
  v152 = (uint64_t)(uintptr_t)v1;
  v153 = (uint64_t)UINT64_C(16);
  v154 = v152 + v153;
  v155 = (uint64_t)v151;
  v156 = (uint64_t)UINT64_C(4);
  v157 = (uint64_t)((uint64_t)v156 >= 64 ? 0 : (uint64_t)v155 << v156);
  v158 = v154 + v157;
  v159 = (void *)(uintptr_t)v158;
  NUPP_MUSTTAIL return NUPP_DISPATCH(v159, v2, v3, v4, v5, v6);
}
]],
    },
    GetCell = {
        exact = [[
block 1()
  v1:int64 = NativeConstant(120)
  v2:voidptr = NativeLoad(p5, v1, {voidptr,nil})
  v3:int64 = NativeConstant(1)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:int64 = NativeConstant(2)
  v6:int64 = ProgramLoad(p1, v5, {uint8,int64})
  v7:uint64 = FrameSlotRead(p6, p2, v6, {uint64,v})
  v8:uint64 = NativeLeafCall({nil,uint64}, v7)
  v9:uint64 = NativeConstant(0)
  v10:boolean = NativeICmp(v8, v9, ==)
  branch v10 ->2(v2, v4, v6, v8) ->5(v2, v4, v6, v8)
block 2(v11:voidptr, v12:int64, v13:int64, v14:uint64)
  v15:uint64 = NativeConstant(4)
  NativeLeafCall({nil,nil}, p5, p6, p1, v15, v11)
  v16:int64 = NativeConstant(8)
  v17:uint64 = NativeLoad(v11, v16, {uint64,nil})
  v18:uint64 = NativeConstant(0)
  v19:boolean = NativeICmp(v17, v18, ==)
  branch v19 ->3(v11, v12, v13, v14) ->4(v11, v12, v13, v14)
block 3(v20:voidptr, v21:int64, v22:int64, v23:uint64)
  nativeFail
block 4(v24:voidptr, v25:int64, v26:int64, v27:uint64)
  nativeFail
block 5(v28:voidptr, v29:int64, v30:int64, v31:uint64)
  jump ->6(v28, v29, v30, v31)
block 6(v32:voidptr, v33:int64, v34:int64, v35:uint64)
  v36:voidptr = NativePointer(v35)
  v37:int64 = NativeConstant(16)
  v38:uint64 = NativeLoad(v36, v37, {uint64,nil})
  v39:voidptr = NativePointer(v38)
  v40:int64 = NativeConstant(0)
  v41:uint64 = NativeLoad(v39, v40, {uint64,nil})
  FrameSlotWrite(p6, p2, v33, v41, {uint64,v})
  v42:uint64 = NativeAddress(p1)
  v43:uint64 = NativeConstant(16)
  v44:uint64 = IAdd(v42, v43)
  v45:voidptr = NativePointer(v44)
  dispatch v45 p2 p3 p4 p5 p6]],
        shape = [[
block 1
  v1:int64 = NativeConstant(120)
  v2:voidptr = NativeLoad(p5, v1, {voidptr,nil})
  v3:int64 = NativeConstant(1)
  v4:int64 = ProgramLoad(p1, v3, {uint8,int64})
  v5:int64 = NativeConstant(2)
  v6:int64 = ProgramLoad(p1, v5, {uint8,int64})
  v7:uint64 = FrameSlotRead(p6, p2, v6, {uint64,v})
  v8:uint64 = NativeLeafCall({nil,uint64}, v7)
  v9:uint64 = NativeConstant(0)
  v10:boolean = NativeICmp(v8, v9, ==)
  branch v10 ->2 ->5
block 2
  v11:uint64 = NativeConstant(4)
  NativeLeafCall({nil,nil}, p5, p6, p1, v11, v12)
  v13:int64 = NativeConstant(8)
  v14:uint64 = NativeLoad(v12, v13, {uint64,nil})
  v15:uint64 = NativeConstant(0)
  v16:boolean = NativeICmp(v14, v15, ==)
  branch v16 ->3 ->4
block 3
  nativeFail
block 4
  nativeFail
block 5
  jump ->6
block 6
  v25:voidptr = NativePointer(v24)
  v26:int64 = NativeConstant(16)
  v27:uint64 = NativeLoad(v25, v26, {uint64,nil})
  v28:voidptr = NativePointer(v27)
  v29:int64 = NativeConstant(0)
  v30:uint64 = NativeLoad(v28, v29, {uint64,nil})
  FrameSlotWrite(p6, p2, v31, v30, {uint64,v})
  v32:uint64 = NativeAddress(p1)
  v33:uint64 = NativeConstant(16)
  v34:uint64 = IAdd(v32, v33)
  v35:voidptr = NativePointer(v34)
  dispatch v35 p2 p3 p4 p5 p6]],
        carried = 20,
        calls = {
            {"nupp.runtime.core.guestops.cellHeader", [[
{}]]},
            {"nupp.runtime.core.guestops.fail", [[
{}]]},
        },
        c = [[
uint64_t guestops_cellHeader (uint64_t);
void guestops_fail (void *, void *, void *, uint64_t, void *);
NUPP_HANDLER uint64_t shipped_GetCell (void *v1, void *v2, void *v3, void *v4, void *v5, void *v6) {
  (void)v1;
  (void)v2;
  (void)v3;
  (void)v4;
  (void)v5;
  (void)v6;
  int64_t v7 __attribute__((unused));
  void * v8 __attribute__((unused));
  int64_t v9 __attribute__((unused));
  int64_t v10 __attribute__((unused));
  int64_t v11 __attribute__((unused));
  int64_t v12 __attribute__((unused));
  uint64_t v13 __attribute__((unused));
  uint64_t v14 __attribute__((unused));
  uint64_t v15 __attribute__((unused));
  bool v16 __attribute__((unused));
  void * v17 __attribute__((unused));
  int64_t v18 __attribute__((unused));
  int64_t v19 __attribute__((unused));
  uint64_t v20 __attribute__((unused));
  uint64_t v25 __attribute__((unused));
  int64_t v26 __attribute__((unused));
  uint64_t v27 __attribute__((unused));
  uint64_t v28 __attribute__((unused));
  bool v29 __attribute__((unused));
  void * v21 __attribute__((unused));
  int64_t v22 __attribute__((unused));
  int64_t v23 __attribute__((unused));
  uint64_t v24 __attribute__((unused));
  void * v30 __attribute__((unused));
  int64_t v31 __attribute__((unused));
  int64_t v32 __attribute__((unused));
  uint64_t v33 __attribute__((unused));
  void * v34 __attribute__((unused));
  int64_t v35 __attribute__((unused));
  int64_t v36 __attribute__((unused));
  uint64_t v37 __attribute__((unused));
  void * v38 __attribute__((unused));
  int64_t v39 __attribute__((unused));
  int64_t v40 __attribute__((unused));
  uint64_t v41 __attribute__((unused));
  void * v42 __attribute__((unused));
  int64_t v43 __attribute__((unused));
  uint64_t v44 __attribute__((unused));
  void * v45 __attribute__((unused));
  int64_t v46 __attribute__((unused));
  uint64_t v47 __attribute__((unused));
  uint64_t v48 __attribute__((unused));
  uint64_t v49 __attribute__((unused));
  uint64_t v50 __attribute__((unused));
  void * v51 __attribute__((unused));
  v7 = (int64_t)UINT64_C(120);
  v8 = native_loadPointer(v5, v7);
  v9 = (int64_t)UINT64_C(1);
  v10 = program_readByte(v1, v9);
  v11 = (int64_t)UINT64_C(2);
  v12 = program_readByte(v1, v11);
  v13 = slots_readValue(v6, v2, v12);
  v14 = guestops_cellHeader(v13);
  v15 = (uint64_t)UINT64_C(0);
  v16 = v14 == v15;
  if (v16) {
    {
      void * t1 = v8;
      int64_t t2 = v10;
      int64_t t3 = v12;
      uint64_t t4 = v14;
      v17 = t1;
      v18 = t2;
      v19 = t3;
      v20 = t4;
    }
    goto b2;
  }
  {
    void * t1 = v8;
    int64_t t2 = v10;
    int64_t t3 = v12;
    uint64_t t4 = v14;
    v21 = t1;
    v22 = t2;
    v23 = t3;
    v24 = t4;
  }
  goto b3;
b2:;
  v25 = (uint64_t)UINT64_C(4);
  guestops_fail(v5, v6, v1, v25, v17);
  v26 = (int64_t)UINT64_C(8);
  v27 = native_load64(v17, v26);
  v28 = (uint64_t)UINT64_C(0);
  v29 = v27 == v28;
  if (v29) {
    {
      void * t1 = v17;
      int64_t t2 = v18;
      int64_t t3 = v19;
      uint64_t t4 = v20;
      v34 = t1;
      v35 = t2;
      v36 = t3;
      v37 = t4;
    }
    goto b5;
  }
  {
    void * t1 = v17;
    int64_t t2 = v18;
    int64_t t3 = v19;
    uint64_t t4 = v20;
    v30 = t1;
    v31 = t2;
    v32 = t3;
    v33 = t4;
  }
  goto b4;
b3:;
  {
    void * t1 = v21;
    int64_t t2 = v22;
    int64_t t3 = v23;
    uint64_t t4 = v24;
    v38 = t1;
    v39 = t2;
    v40 = t3;
    v41 = t4;
  }
  goto b6;
b4:;
  return 0;
b5:;
  return 0;
b6:;
  v42 = (void *)(uintptr_t)v41;
  v43 = (int64_t)UINT64_C(16);
  v44 = native_load64(v42, v43);
  v45 = (void *)(uintptr_t)v44;
  v46 = (int64_t)UINT64_C(0);
  v47 = native_load64(v45, v46);
  slots_writeValue(v6, v2, v39, v47);
  v48 = (uint64_t)(uintptr_t)v1;
  v49 = (uint64_t)UINT64_C(16);
  v50 = v48 + v49;
  v51 = (void *)(uintptr_t)v50;
  NUPP_MUSTTAIL return NUPP_DISPATCH(v51, v2, v3, v4, v5, v6);
}
]],
    },
}
