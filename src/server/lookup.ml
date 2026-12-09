open Neotop_nrepl

(* A doc comment is an ocaml.doc attribute on what it documents. One that
   stands by itself, as the comment a file starts with does, is an
   ocaml.text attribute, which [floating] takes as well. *)
let doc_of_attributes ?(floating = false) (attrs : Parsetree.attributes) =
  List.find_map
    (fun (a : Parsetree.attribute) ->
      match (a.attr_name.txt, a.attr_payload) with
      | ( name,
          PStr
            [
              {
                pstr_desc =
                  Pstr_eval
                    ( {
                        pexp_desc =
                          Pexp_constant { pconst_desc = Pconst_string (s, _, _); _ };
                        _;
                      },
                      _ );
                _;
              };
            ] )
        when name = "ocaml.doc" || name = "doc" || (floating && (name = "ocaml.text" || name = "text")) ->
          Some (String.trim s)
      | _ -> None)
    attrs

let rec components = function
  | Path.Pident id -> [ Ident.name id ]
  | Path.Pdot (p, s) -> components p @ [ s ]
  | Path.Papply (p, _) | Path.Pextra_ty (p, _) -> components p

type unit_source = Interface of Typedtree.signature | Implementation of Typedtree.structure

let units : (string, unit_source option) Hashtbl.t = Hashtbl.create 16

(* What a compilation unit was compiled from, with the doc comments the
   .cmi leaves out: its interface, or its implementation when it has no
   interface of its own. *)
let unit_source unit_name =
  let find ext = try Some (Load_path.find_normalized (unit_name ^ ext)) with Not_found -> None in
  Option.bind
    (match find ".cmti" with Some _ as file -> file | None -> find ".cmt")
    (fun file ->
      match Hashtbl.find_opt units file with
      | Some source -> source
      | None ->
          let source =
            match (Cmt_format.read_cmt file).cmt_annots with
            | Interface sg -> Some (Interface sg)
            | Implementation str -> Some (Implementation str)
            | _ -> None
            | exception _ -> None
          in
          Hashtbl.replace units file source;
          source)

let named name = function Some id -> Ident.name id = name | None -> false

let type_attributes name decls =
  List.find_map
    (fun (d : Typedtree.type_declaration) -> if d.typ_name.txt = name then Some d.typ_attributes else None)
    decls

let rec structure_of (me : Typedtree.module_expr) =
  match me.mod_desc with
  | Tmod_structure str -> Some str
  | Tmod_constraint (me, _, _, _) -> structure_of me
  | _ -> None

(* The module at the end of a path of submodules. *)
let rec submodule source = function
  | [] -> Some source
  | name :: rest -> (
      match source with
      | Interface sg ->
          List.find_map
            (fun (item : Typedtree.signature_item) ->
              match item.sig_desc with
              | Tsig_module { md_id; md_type = { mty_desc = Tmty_signature sg; _ }; _ } when named name md_id ->
                  submodule (Interface sg) rest
              | _ -> None)
            sg.sig_items
      | Implementation str ->
          List.find_map
            (fun (item : Typedtree.structure_item) ->
              match item.str_desc with
              | Tstr_module { mb_id; mb_expr; _ } when named name mb_id ->
                  Option.bind (structure_of mb_expr) (fun str -> submodule (Implementation str) rest)
              | _ -> None)
            str.str_items)

let attributes_in kind name = function
  | Interface sg ->
      List.find_map
        (fun (item : Typedtree.signature_item) ->
          match (kind, item.sig_desc) with
          | `Value, Tsig_value v when Ident.name v.val_id = name -> Some v.val_attributes
          | `Type, Tsig_type (_, decls) -> type_attributes name decls
          | `Module, Tsig_module md when named name md.md_id -> Some md.md_attributes
          | `Modtype, Tsig_modtype mtd when Ident.name mtd.mtd_id = name -> Some mtd.mtd_attributes
          | _ -> None)
        sg.sig_items
  | Implementation str ->
      List.find_map
        (fun (item : Typedtree.structure_item) ->
          match (kind, item.str_desc) with
          | `Value, Tstr_value (_, bindings) ->
              List.find_map
                (fun (vb : Typedtree.value_binding) ->
                  match vb.vb_pat.pat_desc with
                  | Tpat_var (id, _, _) when Ident.name id = name -> Some vb.vb_attributes
                  | _ -> None)
                bindings
          | `Value, Tstr_primitive v when Ident.name v.val_id = name -> Some v.val_attributes
          | `Type, Tstr_type (_, decls) -> type_attributes name decls
          | `Module, Tstr_module mb when named name mb.mb_id -> Some mb.mb_attributes
          | `Modtype, Tstr_modtype mtd when Ident.name mtd.mtd_id = name -> Some mtd.mtd_attributes
          | _ -> None)
        str.str_items

(* The comment a unit starts with. *)
let unit_doc = function
  | Interface sg ->
      List.find_map
        (fun (item : Typedtree.signature_item) ->
          match item.sig_desc with Tsig_attribute a -> doc_of_attributes ~floating:true [ a ] | _ -> None)
        sg.sig_items
  | Implementation str ->
      List.find_map
        (fun (item : Typedtree.structure_item) ->
          match item.str_desc with Tstr_attribute a -> doc_of_attributes ~floating:true [ a ] | _ -> None)
        str.str_items

(* The doc comment where [path] is defined: in a compilation unit's
   source, or for what the toplevel defined itself, on the phrase. *)
let doc_at_definition env kind path =
  try
    (* A module that's another name for a compilation unit, as Option is
       for Stdlib__Option, has its docs at the top of that unit. *)
    let path = if kind = `Module then Env.normalize_module_path None env path else path in
    match (path, kind) with
    | Path.Pdot (parent, name), _ -> (
        match components (Env.normalize_module_path None env parent) with
        | unit_name :: nested ->
            Option.bind (unit_source unit_name) (fun source ->
                Option.bind (submodule source nested) (fun source ->
                    Option.bind (attributes_in kind name source) doc_of_attributes))
        | [] -> None)
    | Path.Pident id, `Value ->
        Option.bind (Hashtbl.find_opt Evaluator.attributes (Ident.name id)) doc_of_attributes
    | _, `Module -> Option.bind (unit_source (List.hd (components path))) unit_doc
    | _ -> None
  with _ -> None

let location (loc : Location.t) =
  let pos = loc.loc_start in
  if loc.loc_ghost || pos.pos_fname = "" || pos.pos_fname = Evaluator.toplevel_name then []
  else
    let file =
      if Filename.is_relative pos.pos_fname then
        try Load_path.find pos.pos_fname with Not_found -> pos.pos_fname
      else pos.pos_fname
    in
    [
      ("file", Bencode.Str file);
      ("line", Bencode.Int pos.pos_lnum);
      (* From 1, as nREPL's clients take it. *)
      ("column", Bencode.Int (pos.pos_cnum - pos.pos_bol + 1));
    ]

let lookup sym =
  let env = !Toploop.toplevel_env in
  match Parse.longident (Lexing.from_string sym) with
  | exception _ -> None
  | lid ->
      let id = Ident.create_local (Longident.last lid) in
      let print pp x = Evaluator.print env pp x in
      let info kind signature doc loc =
        Some
          ([
             ("name", Bencode.Str sym);
             ("kind", Bencode.Str kind);
             ("sig", Bencode.Str signature);
             (* Where clients made for nREPL's own lookup look for it. *)
             ("arglists-str", Bencode.Str signature);
           ]
          @ (match doc with Some d -> [ ("doc", Bencode.Str d) ] | None -> [])
          @ location loc)
      in
      let doc attrs kind path =
        match doc_of_attributes attrs with
        | Some _ as d -> d
        | None -> doc_at_definition env kind path
      in
      let attempt f = try f () with Not_found | Env.Error _ -> None in
      List.find_map attempt
        [
          (fun () ->
            let path, (vd : Types.value_description) = Env.find_value_by_name lid env in
            info "value"
              (print (Printtyp.value_description id) vd)
              (doc vd.val_attributes `Value path)
              vd.val_loc);
          (fun () ->
            let (c : Data_types.constructor_description) = Env.find_constructor_by_name lid env in
            let args = List.map (print Printtyp.type_expr) c.cstr_args in
            let result = print Printtyp.type_expr c.cstr_res in
            let signature =
              if args = [] then Printf.sprintf "%s : %s" c.cstr_name result
              else Printf.sprintf "%s : %s -> %s" c.cstr_name (String.concat " * " args) result
            in
            info "constructor" signature (doc_of_attributes c.cstr_attributes) c.cstr_loc);
          (fun () ->
            let path, (decl : Types.type_declaration) = Env.find_type_by_name lid env in
            info "type"
              (print (Printtyp.type_declaration id) decl)
              (doc decl.type_attributes `Type path)
              decl.type_loc);
          (fun () ->
            let path, (md : Types.module_declaration) = Env.find_module_by_name lid env in
            (* An alias, as the standard library's modules are, says what
               it's another name for, and the docs are where that one is
               defined: the alias's own only point there. *)
            let signature, doc =
              match md.md_type with
              | Mty_alias target ->
                  let target = print Printtyp.path target in
                  ( (if target = sym || target = Ident.name id then "module " ^ sym
                     else Printf.sprintf "module %s = %s" (Ident.name id) target),
                    match doc_at_definition env `Module path with
                    | Some _ as d -> d
                    | None -> doc_of_attributes md.md_attributes )
              | _ ->
                  ( Printf.sprintf "module %s : %s" (Ident.name id) (print Printtyp.modtype md.md_type),
                    doc md.md_attributes `Module path )
            in
            info "module" signature doc md.md_loc);
          (fun () ->
            let path, (mtd : Types.modtype_declaration) = Env.find_modtype_by_name lid env in
            info "module-type"
              (print (Printtyp.modtype_declaration id) mtd)
              (doc mtd.mtd_attributes `Modtype path)
              mtd.mtd_loc);
        ]

(* What a function takes, for a client to show while its arguments get
   typed: each parameter with its label, and the one the next argument
   goes into, given the ones that are there already. [given] has the
   label of each of those, or nothing for one without, and [label] is the
   label of the one being typed, when it has one. *)
let eldoc ~given ~label sym =
  let env = !Toploop.toplevel_env in
  match Env.find_value_by_name (Parse.longident (Lexing.from_string sym)) env with
  | exception _ -> None
  | _, vd ->
      let rec split ty =
        match Types.get_desc (Ctype.expand_head env ty) with
        | Tarrow (l, arg, rest, _) ->
            let params, result = split rest in
            ((l, arg) :: params, result)
        | _ -> ([], ty)
      in
      let params, result = split vd.val_type in
      if params = [] then None
      else
        let name = function Asttypes.Nolabel -> "" | Labelled l | Optional l -> l in
        (* An optional parameter's type is an option: what it's given is
           what's inside. *)
        let shown (l, ty) =
          match l with Asttypes.Optional _ -> (try Typecore.extract_option_type env ty with _ -> ty) | _ -> ty
        in
        let types = List.map shown params in
        let texts =
          Printtyp.wrap_printing_env ~error:false env @@ fun () ->
          (* The result comes last, as it does in the type: an alias is
             spelled out where it's first printed. *)
          Out_type.prepare_for_printing (types @ [ result ]);
          let text ty =
            let s = Format.asprintf "%a" (Format_doc.compat Out_type.prepared_type_expr) ty in
            String.concat " " (List.filter (( <> ) "") (List.map String.trim (String.split_on_char '\n' s)))
          in
          let types = List.map text types in
          text result :: types
        in
        let is_arrow ty = match Types.get_desc ty with Tarrow _ -> true | _ -> false in
        (* Which parameters the arguments so far went into. *)
        let taken = Array.make (List.length params) false in
        let labels = Array.of_list (List.map (fun (l, _) -> name l) params) in
        let find l =
          let rec go i = if i >= Array.length labels then None else if labels.(i) = l && not taken.(i) then Some i else go (i + 1) in
          go 0
        in
        List.iter (fun l -> Option.iter (fun i -> taken.(i) <- true) (find l)) given;
        let active = find (Option.value ~default:"" label) in
        let dicts =
          List.map2
            (fun ((l, _), ty) text ->
              Bencode.Dict
                ([ ("type", Bencode.Str (if is_arrow ty then "(" ^ text ^ ")" else text)) ]
                @ (match l with Asttypes.Nolabel -> [] | _ -> [ ("label", Bencode.Str (name l)) ])
                @ match l with Asttypes.Optional _ -> [ ("optional", Bencode.Int 1) ] | _ -> []))
            (List.combine params types) (List.tl texts)
        in
        Some
          ([ ("name", Bencode.Str sym); ("params", Bencode.List dicts); ("return", Bencode.Str (List.hd texts)) ]
          @ match active with Some i -> [ ("active", Bencode.Int i) ] | None -> [])

(* #doc, a directive of our own: what [lookup] knows, for someone at the
   toplevel. And #typeof, which is utop's: the signature alone, of a name
   in a string. *)
let add_directive () =
  let show ~doc name =
    match lookup name with
    | None -> Printf.printf "Nothing known about %s.\n%!" name
    | Some info ->
        let field key = Bencode.dict_get_str key info in
        Option.iter print_endline (field "sig");
        if doc then Option.iter (fun doc -> Printf.printf "\n%s\n" (String.trim doc)) (field "doc");
        flush stdout
  in
  Toploop.add_directive "doc"
    (Toploop.Directive_ident (fun lid -> show ~doc:true (String.concat "." (Longident.flatten lid))))
    { section = "Environment queries"; doc = "Print the signature and the documentation of a name." };
  Toploop.add_directive "typeof"
    (Toploop.Directive_string (fun name -> show ~doc:false (String.trim name)))
    { section = "Environment queries"; doc = "Print the signature of the name in a string, as in utop." }
