# $autorun
# coding: utf-8
module KiCadConverter
  class KiCadGenerator
    include RBA
    #include MinedaKicadModule
    #include MinedaCommon
    #include MinedaPCellCommonModule
    require 'securerandom'
    
    TARGET_CENTER_X = 150.0  # A4枠(297x210)のほぼ中央
    TARGET_CENTER_Y = 100.0  # A4枠(297x210)のほぼ中央
    SCALE = 1 # 200.0 
    
    def initialize layout, pretty_dir, pretty_lib, layers, lvs_data, ml1, ml2, rsf=1.0, pads_file=nil
      @layout = layout
      @pretty_dir = pretty_dir
      @pretty_lib = pretty_lib
      @layers = layers
      @offset_x = 0.0
      @offset_y = 0.0
      if @lvs_data = lvs_data
        cross_ref = lvs_data.xref
        netlist = @lvs_data.netlist
        @sch_to_dev_map = {}
        @sch_to_circuit = {}

        netlist.each_circuit do |circuit|
          @sch_to_dev_map[circuit.name] ||= {}
          @sch_to_circuit[circuit.name] = circuit
          cross_ref.each_device_pair(circuit) do |pair|
            dev_layout = pair.first
            dev_ref = pair.second
            next unless dev_layout && dev_ref
            center = RBA::ICplxTrans::new(dev_layout.trans, @layout.dbu).disp
            prefix = find_prefix dev_layout.device_class.class.name
            name_ref = prefix + (dev_ref.expanded_name.empty? ? dev_ref.name : dev_ref.expanded_name)
            @sch_to_dev_map[circuit.name][name_ref] = center 
          end
        end
      end
      @ml1 = ml1
      @ml2 = ml2
      @rsf = rsf
      if pads_file && File.exist?(file=File.join(pretty_dir, File.basename(pads_file)))
        @pads_location = YAML.load(File.read file)
      end
      puts "*** #{file} loaded in KiCadGenerator: #{@pads_location}"
    end
    
    def find_prefix device_class_name
      prefix = nil
      case device_class_name
      when 'RBA::DeviceClassResistor', 'RBA::DeviceClassResistorWithBulk'
        prefix = 'R'
      when 'RBA::DeviceClassCapacitor', 'RBA::DeviceClassCapacitorWithBulk'
        prefix = 'C'
      when 'RBA::DeviceClassDiode'
        prefix = 'D'
      when 'RBA::DeviceClassMOS3Transistor', 'RBA::DeviceClassMOS4Transistor'
        prefix = 'M'
      when 'RBA::DeviceClassBJT3Transistor', 'RBA::DeviceClassBJT4Transistor'
        prefix = 'Q' 
      end
      prefix
    end

    def generate_mirrorY_footprint fp_name
      #new_fp_name = fp_name + '_MY'
      new_fp_name = "#{fp_name}_MY"
      my_file = new_fp_name + '.kicad_mod'
      #file = fp_name + '.kicad_mod'
      file = "#{fp_name}.kicad_mod"
      unless File.exist?(File.join(@pretty_dir, file))
        puts "#{file} does not exist!"
        return
      end
      return if File.exist?(File.join(@pretty_dir, my_file)) &&
        (File.mtime(File.join(@pretty_dir, my_file)) > File.mtime(File.join(@pretty_dir, file)))
      content = File.read(File.join(@pretty_dir, file), encoding: 'utf-8')
      content.sub!(/^(\s*\(footprint\s+)"[^"]+"/) do
        "#{$1}\"#{new_fp_name}\""
      end
      content.sub!(/^(\s*\(fp_text value\s+)"[^"]+"/) do
        "#{$1}\"#{new_fp_name}\""
      end
      # (at X Y [ANGLE]) の X 座標を反転
      content.gsub!(/\(at\s+([\d.-]+)\s+([\d.-]+)(?:\s+([\d.-]+))?\)/) do
        x = -$1.to_f
        y = $2.to_f
        angle = $3 ? $3.to_f : 0.0
        # 左右反転すると、個々のパーツが持つ自身の回転角（アングル）も逆回転(符号反転)になります
        angle = (-angle) % 360
        angle_str = angle == 0.0 ? "" : " #{angle.round(2)}"
        "(at #{x.round(2)} #{y.round(2)}#{angle_str})"
      end
      # 直線やグラフィックの座標 (pts (xy X1 Y1) (xy X2 Y2)) などの X 座標を反転
      content.gsub!(/\(xy\s+([\d.-]+)\s+([\d.-]+)\)/) do
        x = -$1.to_f
        y = $2.to_f
        "(xy #{x.round(2)} #{y.round(2)})"
      end
      content.gsub!(/\(start\s+([\d.-]+)\s+([\d.-]+)\)/) do
        x = -$1.to_f
        y = $2.to_f
        "(start #{x.round(2)} #{y.round(2)})"
      end
      content.gsub!(/\(end\s+([\d.-]+)\s+([\d.-]+)\)/) do
        x = -$1.to_f
        y = $2.to_f
        "(end #{x.round(2)} #{y.round(2)})"
      end
      #File.write(my_file, content)
      File.open((File.join @pretty_dir, my_file), 'w'){|f| f.puts content}
      puts "#{File.join @pretty_dir, my_file} created"
    end
    
    def generate_mirrorY_footprints # no longer used
      Dir.glob('*.kicad_mod') {|file|
        my_file = file.sub('.kicad_mod', '_MY.kicad_mod')
        next unless (file =~ /(\S+m[0-9]+_\d+)\.kicad_mod/ || file =~ /(\S+m[0-9]+)\.kicad_mod/)
        next if File.exist?(my_file) && (File.mtime(my_file) > File.mtime(file))
      }
    end
    
    def centerize placement_data
      # 1. 元データの中心（重心）を計算する
      sum_x = 0.0
      sum_y = 0.0
      placement_data.each_value do |item|
        sum_x += item[0].to_f
        sum_y += item[1].to_f
      end
      current_center_x = sum_x / placement_data.size
      current_center_y = sum_y / placement_data.size

      # 2. 目標中央座標へ移動させるためのオフセット量を計算
      offset_x = TARGET_CENTER_X - (current_center_x * SCALE)
      offset_y = TARGET_CENTER_Y - (current_center_y * SCALE)
      [offset_x, offset_y]
    end
    
    def rot_to_am(rotation, mir)
      if mir
        case rotation.to_i
        when 0
          [2, true]
        when 90
          [3, true]
        when 180
          [0, true]
        when 270
          [1, true]
        end
      else
        [rotation.to_i/90, false]
      end
    end
    
    def generate_footprints placement_data, offset_x, offset_y, lib_name
      # フットプリント（footprint）セクションの生成
      @offset_x = offset_x
      @offset_y = offset_y
      footprints_sexpr = ''
      placement_data.each_pair do |ref, item|
        #ref = item[0]        # 素子名 (e.g., M5)
        item.unshift ref
        x = item[1].to_f     # X座標
        y = item[2].to_f     # Y座標
        fp_name = item[3]    # フットプリント名 (e.g., Pch.M0l2.0w6.0m1)
        unless File.exist?(mod_path = File.join(@pretty_dir, "#{fp_name}.kicad_mod"))
          puts "Weird: #{mod_path} does not exist!!!"
        end        
        rot = item[4]
        angle, mirror = rot_to_am(rot.to_f, false)
        # KiCadの座標系（通常はmm）。
        # 必要に応じてGDSの単位（μm等）からmmへのスケール変換（例: x * 0.001）をここで行ってください。
        pos_x = ((x * SCALE) + @offset_x).round(6)
        pos_y = ((y * SCALE) + @offset_y).round(6)

        uuid = SecureRandom.uuid
        fp_body = get_footprint_body(fp_name, ref, Trans.new(angle, false, ((x/@rsf)/@layout.dbu).to_i, (-(y/@rsf)/@layout.dbu).to_i))
        sexpr = ''
        sexpr << "  (footprint \"#{lib_name}:#{fp_name}\" (at #{pos_x} #{pos_y} #{rot}) (layer \"F.Cu\")\n"
        sexpr << "    (tstamp \"#{uuid}\")\n"
        sexpr << "    (at #{pos_x} #{pos_y})\n"
        sexpr << "    (descr \"Generated from KLayout PCell\")\n"
        sexpr << "    (property \"Reference\" \"#{ref}\" (at 0 -1 0) (layer \"F.SilkS\")\n"
        sexpr << "      (effects (font (size 2 2) (thickness 0.15)))\n"
        sexpr << "    )\n"
        sexpr << "    (property \"Value\" \"#{fp_name}\" (at 0 1 0) (layer \"F.Fab\")\n"
        sexpr << "      (effects (font (size 2 2) (thickness 0.15)))\n"
        sexpr << "    )\n"
        footprints_sexpr << sexpr + fp_body + "  )\n\n"
      end
      [footprints_sexpr, @pads_location]
    end
    
    # フットプリントファイル(.kicad_mod)から中身（形状部分）を抽出する関数
    def get_footprint_body(fp_name, ref, trans)
      lines = File.read(mod_path = File.join(@pretty_dir, "#{fp_name}.kicad_mod"))
      lines.sub!(/fp_text reference \"\S+\"/, "fp_text reference \"#{ref}\"")
      # 最初の行 (footprint ...) と最後の行 ) を除いた、中身の行だけを結合する
      body_lines = lines.split("\n")[1...-1]
      puts ref
      @pads_location ||= {}
      @pads_location[ref] ||= []
      count = 0
      @lvs_data && body_lines.each{|line|
        if line =~ /\(pad .*\(at (\S+) (\S+)\)/
          if placement = @pads_location[ref][count]
            pos_x =  placement[0] 
            pos_y = placement[1] 
            point = Point.new(pos_x, pos_y)
          else
            pos_x = ($1.to_f / @layout.dbu).to_i
            pos_y = (-$2.to_f / @layout.dbu).to_i
            point = trans*Point.new(pos_x, pos_y)
          end
          if net_name = @lvs_data.probe_net(@ml1.data, point)
            line.sub! /\)\) *$/, ") (net \"#{net_name}\"))"
            puts line
            puts "#{point} => #{net_name}"
          else
            puts line
            puts "No net_name at #{point}"
            puts
          end
          @pads_location[ref][count] = [point.x, point.y]
          count = count + 1
        end
      }
      body_lines ? body_lines.join("\n"): ""
    end

    def write_pcb footprints, segments, pcb_file
      File.write(pcb_file, <<EOF
(kicad_pcb
	(version 20260206)
	(generator "pcbnew")
	(generator_version "10.0")
	(general
		(thickness 1.6)
		(legacy_teardrops no)
	)
	(paper "A4")
	(layers
		(0 "F.Cu" signal)
		(2 "B.Cu" signal)
		(9 "F.Adhes" user "F.Adhesive")
		(11 "B.Adhes" user "B.Adhesive")
		(13 "F.Paste" user)
		(15 "B.Paste" user)
		(5 "F.SilkS" user "F.Silkscreen")
		(7 "B.SilkS" user "B.Silkscreen")
		(1 "F.Mask" user)
		(3 "B.Mask" user)
		(17 "Dwgs.User" user "User.Drawings")
		(19 "Cmts.User" user "User.Comments")
		(21 "Eco1.User" user "User.Eco1")
		(23 "Eco2.User" user "User.Eco2")
		(25 "Edge.Cuts" user)
		(27 "Margin" user)
		(31 "F.CrtYd" user "F.Courtyard")
		(29 "B.CrtYd" user "B.Courtyard")
		(35 "F.Fab" user)
		(33 "B.Fab" user)
	)
	(setup
		(pad_to_mask_clearance 0)
		(allow_soldermask_bridges_in_footprints no)
		(tenting
			(front yes)
			(back yes)
		)
		(covering
			(front no)
			(back no)
		)
		(plugging
			(front no)
			(back no)
		)
		(capping no)
		(filling no)
		(pcbplotparams
			(layerselection 0x00000000_00000000_55555555_5755f5ff)
			(plot_on_all_layers_selection 0x00000000_00000000_00000000_00000000)
			(disableapertmacros no)
			(usegerberextensions no)
			(usegerberattributes yes)
			(usegerberadvancedattributes yes)
			(creategerberjobfile yes)
			(dashed_line_dash_ratio 12)
			(dashed_line_gap_ratio 3)
			(svgprecision 4)
			(plotframeref no)
			(mode 1)
			(useauxorigin no)
			(pdf_front_fp_property_popups yes)
			(pdf_back_fp_property_popups yes)
			(pdf_metadata yes)
			(pdf_single_document no)
			(dxfpolygonmode yes)
			(dxfimperialunits yes)
			(dxfusepcbnewfont yes)
			(psnegative no)
			(psa4output no)
			(plot_black_and_white yes)
			(sketchpadsonfab no)
			(plotpadnumbers no)
			(hidednponfab no)
			(sketchdnponfab yes)
			(crossoutdnponfab yes)
			(subtractmaskfromsilk no)
			(outputformat 1)
			(mirror no)
			(drillshape 1)
			(scaleselection 1)
			(outputdirectory "")
		)
	)
#{footprints}
#{segments}
	(embedded_fonts no)
)
EOF
                )
    end
    
    def generate_kicad_box inst, box, layer='F.Cu', trans
      name = inst.cell.name
      x = trans*inst.trans.disp.x
      y = trans*inst.trans.disp.y
      segment = <<EOF
        (footprint "#{name}" (layer "#{layer}") (at 0 0)
            (pad "" smd rect 
                (at #{(x*@layout.dbu+@offset_x).round(2)} #{(-y*@layout.dbu+@offset_y).round(2)}) 
                (size #{(box.width*@layout.dbu).round(2)} #{(box.height*@layout.dbu).round(2)})
                (layers "#{layer}") (net 0 "")
                ))        
EOF
      segment
    end
    
    def generate_contact name, box, layer_name='F.Cu', fill=false
      x = box.center.x*@layout.dbu+@offset_x
      y = -box.center.y*@layout.dbu+@offset_y
      width = box.width*@layout.dbu
      height = box.height*@layout.dbu
      x1, y1 = [x - width/2, y - height/2]
      x2, y2 = [x + width/2, y + height/2]
      segment = <<EOF
  (footprint "#{name}" (layer "#{layer_name}") (at 0 0)
         (fp_poly (pts (xy #{x1.round(2)} #{y1.round(2)}) (xy #{x1.round(2)} #{y2.round(2)})
                       (xy #{x2.round(2)} #{y2.round(2)}) (xy #{x2.round(2)} #{y1.round(2)}))
             (stroke (width 0.05) (type solid)) (fill #{fill ? 'solid' : 'none'}) (layer \"#{layer_name}\")
         ))        
EOF
      segment
    end
    
    #MAX_PATH_WIDTH = 5
    def generate_net_rail_pad_for_BOX box, layer_name='F.Cu', net_name=''
      x = box.center.x*@layout.dbu
      y = -box.center.y*@layout.dbu
      segment = <<EOF
  (footprint "Net_Rail_Pad_for_BOX" (layer "#{layer_name}") (at 0 0)
      (pad "" smd rect 
          (at #{(x+@offset_x).round(2)} #{(y+@offset_y).round(2)}) 
          (size #{(box.width*@layout.dbu).round(2)} #{(box.height*@layout.dbu).round(2)})
          (layers "#{layer_name}") (net "#{net_name}")))
EOF
      segment
    end
    
    def polygon_points polygon
      points = ''
      polygon && polygon.each_point_hull{|e|
        points << " (xy #{(e.x*@layout.dbu+@offset_x).round(2)} #{(-e.y*@layout.dbu+@offset_y).round(2)})"
      }
      points
    end
    private :polygon_points
    
    def generate_zone polygon, filled_polygon, net_name, layer_name='F.Cu'
      polygon ||= filled_polygon
      segment = <<EOF
(zone
    (net "#{net_name}") (layer "#{layer_name}")
    (uuid #{SecureRandom.uuid})
    (hatch edge 0.5)
    (connect_pads yes
    (clearance 0.5)
    )
    (min_thickness 0.25)
    (fill yes
        (thermal_gap 0.5)
        (thermal_bridge_width 0.5)
        (island_removal_mode 0)
    )
    (polygon
        (pts
	  #{polygon_points polygon}
        )
    )
    (filled_polygon
        (layer "#{layer_name}")
        (pts
	  #{polygon_points filled_polygon}
        )
    )
    )
EOF
      segment
    end
    
    def complex_path_to_kicad_pads path, net_name, layer='F.Cu'
      # Pathの太さ（幅）をmmに変換
      width_mm = path.width * @layout.dbu
      
      # ネット名・ネット情報の取得
      net_name ||= ""
      net_id = (net_name == "" || net_name.nil?) ? 0 : 1
      net_name_str = net_name.nil? ? "" : net_name.to_s

      # 1. Pathの全頂点を配列に格納 (ここではKLayoutの生の座標(mm)のまま保持)
      points = []
      path.each_point do |p|
        points << [p.x, p.y]
      end
      
      #kicad_pads = "(footprint \"Net_Rail_Pad\" (layer \"#{layer}\") (at 0 0)\n"
      kicad_pads = ""
      
      # 2. each_cons(2) で2点ずつ直接取り出す
      pp = nil
      # puts "points = #{points}"
      points.each_cons(2) do |p1, p2|
        # puts "p1, p2, pp = #{[p1, p2, pp]}"
        kicad_pads << <<EOF
      (segment
          (start #{(p1[0]*@layout.dbu + @offset_x).round(2)} #{(-p1[1]*@layout.dbu + @offset_y).round(2)})
          (end #{(p2[0]*@layout.dbu + @offset_x).round(2)} #{(-p2[1]*@layout.dbu + @offset_y).round(2)})
          (width #{width_mm})
          (layer "#{layer}")
          (net "#{net_name_str}")
          (uuid #{SecureRandom.uuid})
          )
EOF
        pp = p2
      end
      #kicad_pads << ")\n"
      kicad_pads
    end
    
    def find_dev_name circuit, box
      puts "== Box x:#{[box.left,box.right]} y:#{[box.bottom,box.top]} =================="
      @sch_to_dev_map[circuit].each{|dev_name, point|
        #puts "#{dev_name}@[#{point.x}, #{point.y}]:#{point.x < box.left|| box.right < point.x}|#{point.y < box.bottom || box.top < point.y}"
        point_x = point.x*@rsf
        point_y = point.y*@rsf
        puts "Check if #{dev_name}@[#{point_x}, #{point_y}] is inside box"
        next if point_x < box.left|| box.right < point_x
        next if point_y < box.bottom || box.top < point_y
        puts "---> Yes #{dev_name} is inside box"
        return dev_name
      }
      puts 'Nothing found inside the box'
      nil
    end  
    
    def convert_cell_to_kicad_footprint cell, trans = Trans::R0, l
      pcb_file = File.join(@pretty_dir, cell.name + '.kicad_pcb')
      pads_file = File.join(@pretty_dir, cell.name + '.yaml')
      kicad_elements = {}
      refs = {}
      count = 0
      segments = ''
      cell.each_inst{|inst|
        next if inst.cell.is_leaf?
        #top_cell.begin_instances_rec.each{|iter|
        #  inst = iter.inst_cell
        puts "#{inst.cell.name}(#{inst.property('name') || inst.property(1)}): #{(trans*inst.trans).to_s}"
        if inst.cell.is_library_cell?
          if inst.is_pcell?
            unless File.extname(@pretty_dir) == '.pretty'
              raise "KLayout to KiCad converter works only under directory whose extention is '.pretty'"
            end
            l=inst.pcell_parameter 'l'
            w=inst.pcell_parameter('w') || 2.0
            m=inst.pcell_parameter('n') || 0
            next unless l && w
            kicad_cell_name = "#{inst.cell.library.class.name.sub(/::.*$/,'')}\##{inst.cell.name.sub(/\$.*$/,'')}.l#{l.round(2)}w#{w.round(2)}m#{m||0}"
            # inst.pcell_declaration.get_parameters.map{|p| [p.type, p.name, inst.pcell_parameter(p.name)]}
            #if inst.pcell_parameter('with_pcont')
            options = ''
            inst.pcell_declaration.get_parameters.each{|p|
              if p.type == 3
                options << (inst.pcell_parameter(p.name) ? '1' : '0')
              end
            }
            kicad_cell_name << "_#{options}" if options.length >= 7
          else # static cell like one in standard cell library
            kicad_cell_name = generate_cell_footprint(inst.cell)
            #generate_mirrorY_footprint kicad_cell_name
            next if kicad_cell_name.nil?
          end 
          generate_mirrorY_footprint kicad_cell_name 
        elsif inst.is_regular_array?
          puts "#(inst.name} is regular array"
        else
          kicad_cell_name = inst.cell.name
          if refs[kicad_cell_name].nil?
            pcb_file2 = File.join(@pretty_dir, kicad_cell_name + '.kicad_pcb')
            refs[kicad_cell_name] = convert_cell_to_kicad_footprint inst.cell, trans*inst.trans
            if kicad_cell_name[-3..-1] != '_MY' && File.exist?(pcb_file2)      
              pins = inst.property('pins') || inst.property(3)
              ext_cell_pins = extract_cell_pins inst.cell
              pcb_to_mod pcb_file2, pins_to_pads(pins), ext_cell_pins
              generate_mirrorY_footprint kicad_cell_name # will generate mod_path
            else
              puts "#{pcb_file2} does not exist, so footprint (.kicad_mod) is not created" 
            end
          end
        end
        infile = File.join(@pretty_dir, kicad_cell_name) + '.kicad_mod'
        name = nil
        if File.exist?(infile)
          count = count + 1
          if @lvs_data
            puts "@sch_to_dev_map[#{kicad_cell_name}]=#{@sch_to_dev_map[kicad_cell_name]}"
            if @sch_to_dev_map[cell.name] == {}
              cross_ref = @lvs_data.xref
             # cross_ref.each_subcircuit_pair(@sch_to_circuit[cell.name]){|sc|
              cross_ref.each_circuit_pair{|sc|
                next if sc.second.nil?
                puts [sc.first.name, sc.second.name].inspect
                if sc.first.name == kicad_cell_name
                  if $x_list && $x_list[sc.second.name.to_i - 1]
                    name = $x_list[sc.second.name.to_i - 1]
                  else
                    name = 'X' + sc.second.name
                  end
                end
              }
            else
              name = find_dev_name kicad_cell_name, trans*inst.bbox  
            end       
          else
            name = inst.property('name') || inst.property(1)
            if name.nil? || kicad_elements[name]
              name = inst.cell.name.sub(/\$.*$/,'')+count.to_s        
            end
          end
        else
          puts "#{infile} does not exist!"
          next
        end
        rot = (trans*inst.trans).to_s.sub(/ .*$/, '').upcase
        kicad_cell_name << '_MY' if rot.start_with? 'M'
        angle = case rot
                when 'R0'     then 0
                when 'R90'    then 90
                when 'R180'   then 180
                when 'R270'   then 270
                when 'M0'     then 180
                when 'M45'    then 270
                when 'M90'    then 0
                when 'M135'   then 90
                else
                  warn "未知の変換指示です: #{rot}"
                  0
                end
        puts "set kicad_elements[#{name}] for #{kicad_cell_name}"
        kicad_elements[name] = [(inst.trans.disp.x*@layout.dbu).round(6), (-(inst.trans.disp.y)*@layout.dbu).round(6), 
                                kicad_cell_name, angle]
      }
      # kicad_elements
      puts 'kicad_elements=', kicad_elements.inspect
      if cell.is_top?
        offset_x, offset_y = centerize kicad_elements
        offset_x = 0.0 if offset_x.abs < 30.0
        offset_y = 0.0 if offset_y.abs < 30.0
      else
        offset_x = offset_y = 0.0
      end  
      if kicad_elements.size > 0 
        footprints, pads_location = generate_footprints kicad_elements, offset_x, offset_y, @pretty_lib # pcell_lib
      end
=begin
      kicad_elements.each{|ref, item|
        #item.unshift ref
        fp_name = item[3]    # フットプリント名 (e.g., Pch.M0l2.0w6.0m1)
        generate_mirrorY_footprint fp_name
      }
=end
      File.open(pads_file, 'w'){|f| f.puts pads_location.to_yaml}
      segments = convert_paths_and_cells_to_kicad_segments cell
      write_pcb footprints, segments, pcb_file
      puts "KiCad PCB successfully generated: #{pcb_file}"
      puts "PADS location for #{cell.name} stored in #{pads_file}"
      kicad_elements   
    end
    
    def pins_to_pads pins # 'pins': '1=/In 2=/Out 3=/VDD' for KiCad(EEschema)
      result = {}
      pins && pins.split.map{|s| 
        s =~ /(\d+) *=\/*(\S+)/
        result[$2] = $1
      }
      result
    end

    def extract_cell_pins cell
      if @lvs_data
        get_cell_pins_from_reference_terminals cell
      else
        extract_cell_pins_having_vias cell
      end
    end
=begin
# old coPilot    
  def get_cell_pins_from_reference_terminals(cell)
    ext_cell_pins = []
    #
    # レイヤ取得
    #
    cnt_li = @layers['CNT']
    cnt_region = RBA::Region::new(
      cell.begin_shapes_rec(cnt_li)
    )
    #
    # Match回路取得
    #
    cp = nil
    @lvs_data.xref.each_circuit_pair do |c|
      next unless c.status.to_s == "Match"
      cp = c
      break
    end
    raise "No matched circuit pair found" if cp.nil?
    #
    # 重複防止
    #
    placed = {}
    @lvs_data.xref.each_net_pair(cp) do |np|
      next unless np.status.to_s == "Match"
      next if np.first.nil?
      next if np.second.nil?
      layout_net = np.first
      ref_name   = np.second.expanded_name
      next if placed[ref_name]
      #
      # terminal毎に調査
      #
      layout_net.each_terminal do |term|
        terminal_region = RBA::Region::new
        @lvs_data.shapes_of_terminal(term).each do |_layer, region|
          terminal_region += region
        end
        #
        # terminal領域内のCNT抽出
        #
        pin_cnts = cnt_region & terminal_region
        next if pin_cnts.is_empty?
        #
        # 最大CNT採用
        #
        best_box  = nil
        best_area = -1
        pin_cnts.each do |poly|
          box  = poly.bbox
          area = box.width * box.height
          if area > best_area
            best_area = area
            best_box  = box
          end
        end
        next unless best_box
        cx = best_box.center.x
        cy = best_box.center.y
        size = [
          best_box.width,
          best_box.height
        ].max
        ext_cell_pins << [
          ref_name,
          cx,
          cy,
          size
        ]
        puts "#{ref_name} => CNT @ #{cx},#{cy}"
        placed[ref_name] = true
        break
      end
    end
    puts "ext_cell_pins = #{ext_cell_pins}"
    ext_cell_pins
  end
=end
=begin
# by ChatGPT
def get_cell_pins_from_reference_terminals(cell)

  layout = cell.layout

  # ============================================================
  # 1. 使用レイヤの定義
  # ============================================================

  layer_ids = {
    :CNT   => @layers['CNT'],
    :ML1   => @layers['F.Cu'],
    :VIA1  => @layers['VIA1'],
    :ML2   => @layers['B.Cu'],
    :Parea => @layers['Parea'],
    :Narea => @layers['Narea']
  }

  # 抽出結果
  ext_cell_pins = []
  # ネット名の重複処理防止
  placed = {}
  # CNTの重複登録防止
  seen_pins = {}
  # ============================================================
  # 2. Terminalから指定レイヤのRegionを取得
  # ============================================================
  region_from_terminal = lambda do |regions, layer_id|
    pair = regions.find do |layer, _region|
      layer == layer_id
    end

    if pair
      pair[1]
    else
      RBA::Region.new
    end
  end
  # ============================================================
  # 3. Cell全体のレイヤRegionを取得
  # ============================================================
  cell_layer_region = lambda do |layer_id|
    RBA::Region.new(
      cell.begin_shapes_rec(layer_id)
    )
  end
  # ============================================================
  # 4. BOXとRegionの重なり判定
  # ============================================================
  box_overlaps_region = lambda do |box, region|
    box_region = RBA::Region.new(box)
    !(box_region & region).is_empty?
  end
  # ============================================================
  # 5. BOXがRegionに完全に含まれるか判定
  # ============================================================
  box_inside_region = lambda do |box, region|
    box_region = RBA::Region.new(box)
    (box_region - region).is_empty?
  end
  # ============================================================
  # 6. Narea / Pareaを取得
  # ============================================================
  narea_region = cell_layer_region.call(layer_ids[:Narea])
  parea_region = cell_layer_region.call(layer_ids[:Parea])
  # ============================================================
  # 7. 最初のMatch回路を取得
  # ============================================================
  cp = nil
  @lvs_data.xref.each_circuit_pair do |c|
    next unless c.status.to_s == "Match"
    cp = c
    break
  end
  raise "No matched circuit pair found" if cp.nil?
  # ============================================================
  # 8. Layout Net -> Reference Net
  # ============================================================
  @lvs_data.xref.each_net_pair(cp) do |np|
    next unless np.status.to_s == "Match"
    next if np.first.nil?
    next if np.second.nil?
    layout_net = np.first
    ref_name = np.second.expanded_name
    puts ""
    puts "========================================"
    puts "#{ref_name} found!"
    puts "========================================"
    # 同じネット名を処理済みならスキップ
    next if placed[ref_name]
    found_for_net = false
    # ==========================================================
    # 9. Netに属する全Terminalを調査
    # ==========================================================
    layout_net.each_terminal do |term|
      # Terminalに属するレイヤごとのRegion
      regions = @lvs_data.shapes_of_terminal(term)
      # --------------------------------------------------------
      # 各レイヤのRegionを取得
      # --------------------------------------------------------
      cnt_region = region_from_terminal.call(regions, layer_ids[:CNT])
      ml1_region = region_from_terminal.call(regions, layer_ids[:ML1])
      via1_region = region_from_terminal.call(regions,layer_ids[:VIA1])
      ml2_region = region_from_terminal.call(regions,layer_ids[:ML2])
      # CNTが存在しなければ次のTerminalへ
      next if cnt_region.is_empty?
      # ML1が存在しなければ次のTerminalへ
      next if ml1_region.is_empty?
      puts "  CNT count = #{cnt_region.count}"
      # ========================================================
      # 10. CNTをすべて調査
      # ========================================================
      cnt_region.each do |polygon|
        # CNTのBOX
        box = polygon.bbox
        # ------------------------------------------------------
        # CNTとML1の接続確認
        # ------------------------------------------------------
        has_ml1 = box_overlaps_region.call(box, ml1_region)
        next unless has_ml1
        # ------------------------------------------------------
        # VIA1 / ML2の接続情報
        # ------------------------------------------------------
        has_via1 = box_overlaps_region.call(box, via1_region)
        has_ml2 = box_overlaps_region.call(box, ml2_region)
        # ------------------------------------------------------
        # 端子種類による分類
        # ------------------------------------------------------
        if ref_name =~ /VDD/i
          # VDD:
          # Nareaに完全に含まれるCNTだけを採用
          next unless box_inside_region.call(
            box,
            narea_region
          )
          puts "  VDD CNT detected"
        elsif ref_name =~ /VSS/i
          # VSS:
          # Pareaに完全に含まれるCNTだけを採用
          next unless box_inside_region.call(
            box,
            parea_region
          )
          puts "  VSS CNT detected"
        end

        # ------------------------------------------------------
        # CNTの中心座標
        # ------------------------------------------------------
        center = box.center
        x = center.x
        y = center.y
        # 従来仕様に合わせて幅を保存
        size = box.width
        # ------------------------------------------------------
        # 同じネット、同じ座標の重複登録防止
        # ------------------------------------------------------
        pin = [
          ref_name,
          x,
          y,
          size
        ]
        next if seen_pins[pin]
        # ------------------------------------------------------
        # 抽出結果に追加
        # ------------------------------------------------------
        ext_cell_pins << pin
        seen_pins[pin] = true
        found_for_net = true
        # ------------------------------------------------------
        # ログ出力
        # ------------------------------------------------------
        puts "  CNT BOX = #{box}"
        puts "  #{ref_name} at @#{[x, y]}"
        puts "  ML1  = #{has_ml1}"
        puts "  VIA1 = #{has_via1}"
        puts "  ML2  = #{has_ml2}"
      end
    end
    # ==========================================================
    # 11. 全Terminalの処理が終わってから登録済みにする
    # ==========================================================
    placed[ref_name] = true if found_for_net
  end
  # ============================================================
  # 12. 最終結果
  # ============================================================
  puts ""
  puts "========================================"
  puts "Final ext_cell_pins"
  puts "========================================"
  ext_cell_pins.each do |pin|
    puts pin.inspect
  end
  puts ""
  puts "Total pins = #{ext_cell_pins.size}"
  puts "ext_cell_pins = #{ext_cell_pins}"
  ext_cell_pins
end
=end
#=begin
# gemini
def get_cell_pins_from_reference_terminals(cell)
  layout = cell.layout

  # レイヤインデックス取得（必要に応じて変更）
  l_cnt   = @layers['CNT']   # CNT
  l_parea = @layers['Parea']  # Parea (VSS)
  l_narea = @layers['Narea']  # Narea (VDD)
  # l_ml1   = layout.layer(8, 0)   # ML1（必要応じて併用）
  # l_via1  = layout.layer(9, 0)   # VIA1
  # l_ml2   = layout.layer(10, 0)  # ML2

  # サブセル階層も含めてリージョン化（セル直下のみなら cell.shapes(...) に変更可）
  cnt_all   = RBA::Region.new(cell.begin_shapes_rec(l_cnt))
  parea_all = RBA::Region.new(cell.begin_shapes_rec(l_parea))
  narea_all = RBA::Region.new(cell.begin_shapes_rec(l_narea))

  # VDD / VSS 用の CNT 候補（Narea / Parea に囲まれた＝内包される CNT）
  vdd_cnt_candidates = cnt_all.inside(narea_all)
  vss_cnt_candidates = cnt_all.inside(parea_all)

  ext_cell_pins = []
  placed = {}

  # 最初の Match 回路を取得
  cp = nil
  @lvs_data.xref.each_circuit_pair do |c|
    if c.status.to_s == "Match"
      cp = c
      break
    end
  end
  raise "No matched circuit pair found" if cp.nil?

  # Layout Net -> Reference Net
  @lvs_data.xref.each_net_pair(cp) do |np|
    next unless np.status.to_s == "Match"
    next if np.first.nil? || np.second.nil?

    layout_net = np.first
    ref_name   = np.second.expanded_name
    next if placed[ref_name]

    # 端子ごとの CNT 候補を収集
    target_cnt_region = RBA::Region.new

    layout_net.each_terminal do |term|
      term_shapes = @lvs_data.shapes_of_terminal(term)
      next if term_shapes.nil?

      # shapes_of_terminal の戻り値形式に対応
      regions = term_shapes.is_a?(RBA::Region) ? [term_shapes] : term_shapes.values

      regions.each do |term_reg|
        next if term_reg.nil? || term_reg.is_empty?

        case ref_name
        when "VDD"
          # Narea 内の CNT のうち、VDD 端子領域と重なるもの
          target_cnt_region |= vdd_cnt_candidates.interacting(term_reg)
        when "VSS"
          # Parea 内の CNT のうち、VSS 端子領域と重なるもの
          target_cnt_region |= vss_cnt_candidates.interacting(term_reg)
        else
          # D などの一般入出力端子：端子領域に含まれる/重なる CNT BOX を抽出
          # ※ ML1/VIA1/ML2 との接続をさらに絞りたい場合はここで interacting を追加可能
          target_cnt_region |= cnt_all.interacting(term_reg)
        end
      end
    end

    # 抽出した CNT BOX から座標を決定（複数ある場合は先頭または代表を選択）
    if !target_cnt_region.is_empty?
      # 安定化のため座標順（Y→X）にソートして先頭を採用
      polys = target_cnt_region.each.to_a.sort_by { |p| [p.bbox.bottom, p.bbox.left] }
      box = polys.first.bbox
      center = box.center

      puts "#{ref_name} found! CNT box at @#{[center.x, center.y]} (#{box.width}x#{box.height})"
      ext_cell_pins << [ref_name, center.x, center.y, box.width]
      placed[ref_name] = true
    else
      puts "WARN: No CNT found for #{ref_name}"
    end
  end

  puts "ext_cell_pins = #{ext_cell_pins}"
  ext_cell_pins
end
#=end   
    def extract_cell_pins_having_vias cell
      text_layer = @layers['TEXT']
      box_layer = @layers['Via']
      square_boxes = []
      texts = []
      # --- 1. 再帰的シェイプイテレータを使用して全階層からBoxとTextを抽出 ---
      # KLayoutの RecursiveShapeIterator を直接生成することで、下位セル(Viaなど)のバウンディングボックスやトランスフォームを確実に拾います。
      # VIA1（正方形Box）の回収
      it_box = @layout.begin_shapes(cell, box_layer)
      while !it_box.at_end?
        shape = it_box.shape
        if shape.is_box?
          box = shape.box
          # 幅と高さが完全に一致＝正方形
          if box.width == box.height
            # 現在の階層位置のトランスフォーム(累積座標変換)を適用してtop_cell基準にする
            transformed_box = box.transformed(it_box.trans)
            square_boxes << transformed_box
          end
        end
        it_box.next
      end
      # 2. Textの取得
      cell.shapes(text_layer).each do |shape|
        texts << shape.text if shape.is_text?
      end
      results = []
      puts result_output = "--- セル: #{cell.name} のピン抽出結果（正方形中心座標） ---\n"
      pin_count = 0
      # すでに処理したBoxのセンター座標を記録する配列（重複防止用）
      processed_centers = []
      # 正方形BoxとTextの当たり判定
      texts.each do |text|
        text_point = Point::new(text.x, text.y)
        square_boxes.each do |box|
          if box.contains?(text_point)
            box_center = box.center
            # 【重要】もしこのBoxのセンターがすでにピン登録済みなら、今回のテキスト（例: "via"）は無視してスキップ
            if processed_centers.include?(box_center)
              break # このテキストはすでに処理済みのBoxに入っているので、次のテキストへ
            end
            pin_name = text.string
            # お使いの環境に合わせて、"via" などの明らかにピン名ではない配線名のテキストを除外したい場合の安全弁
            # if pin_name.downcase.include?("via")
            #   next
            # end
            x_um = box_center.x #* @layout.dbu
            y_um = -box_center.y #* @layout.dbu
            size_um = box.width #* @layout.dbu
            result_output += "ピン名: #{pin_name}(#{pin_count}) -> センター座標: (#{x_um* @layout.dbu}, #{y_um* @layout.dbu}) um [正方形サイズ: #{size_um* @layout.dbu} um]\n"
            results << [pin_name, x_um, y_um, size_um]
            pin_count += 1
            # このBoxは処理したことを記録
            processed_centers << box_center
            break 
          end
        end
      end
      puts result_output
      results
    end
    
    def generate_box name, box, layer_name='F.Cu', fill=false
      x = box.center.x*@layout.dbu+@offset_x
      y = -box.center.y*@layout.dbu+@offset_y
      width = box.width*@layout.dbu
      height = box.height*@layout.dbu
      x1, y1 = [x - width/2, y - height/2]
      x2, y2 = [x + width/2, y + height/2]
      segment = <<EOF
         (fp_poly (pts (xy #{x1.round(2)} #{y1.round(2)}) (xy #{x1.round(2)} #{y2.round(2)})
                       (xy #{x2.round(2)} #{y2.round(2)}) (xy #{x2.round(2)} #{y1.round(2)}))
             (stroke (width 0.05) (type solid)) (fill #{fill ? 'solid' : 'none'}) (layer \"#{layer_name}\")
         )       
EOF
      segment
    end    
    
    def generate_cell_footprint cell
      @kicad = ''
      pins = extract_cell_pins cell
      if pins.size == 0
        puts "#{cell.name} footprint is not generated"
        return nil
      end
      pins.each_with_index{|p, i|
        name, x, y, w = p
        #@kicad && MinedaPCellCommon.new.via1_to_kicad_TH(i+1, Box.new(x - w/2, -(y - w/2), x + w/2, -(y + w/2)))
        @kicad && @kicad << generate_box(name, Box.new(x - w/2, -(y - w/2), x + w/2, -(y + w/2)), 'F.Fab')
      }
      @kicad &&  @kicad << generate_box(cell.name, cell.bbox, 'B.SilkS')
      footprint_name = cell.name
      s_expr =  "(footprint \"#{footprint_name}\"\n"
      s_expr += "  (version 20240101)\n"
      s_expr += "  (generator \"KLayout_Ruby_Script\")\n"
      s_expr += "  (layer \"F.Cu\")\n"
      s_expr += "  (descr \"Generated automatically from KLayout PCell\")\n"
      # デフォルトの参照符号（Reference）と値（Value）のテキスト配置
      s_expr += "  (fp_text reference \"REF**\" (at 2.5 -2) (layer \"F.Fab\") (effects (font (size 2.5 2.5) (thickness 0.15))))\n"
      s_expr += "  (fp_text value \"#{footprint_name}\" (at 2.5 -10) (layer \"F.SilkS\") (effects (font (size 2.5 2.5) (thickness 0.15))))\n"
      s_expr += "#{@kicad})\n"    
      kicad_mod_path = File.join(@pretty_dir, "#{footprint_name}.kicad_mod")
      File.open(kicad_mod_path, 'w'){|f| f.puts s_expr}
      puts "#{kicad_mod_path} created"
      footprint_name
    end
    
    def convert_paths_and_cells_to_kicad_segments cell, trans = Trans::R0
      segments = ''
      cell.each_inst{|inst|
        if inst.is_pcell?
          next
        elsif inst.cell.name.sub(/\$.*$/, '') == 'Via'
          if @lvs_data
            probe_point = inst.bbox.center
            net_name = @lvs_data.probe_net(@ml1.data, probe_point) 
          # puts "#{net_name}@#{probe_point/1000}"
          else
            net_name = inst.property('net') || inst.property(1)
          end
          width = inst.cell.bbox.width*@layout.dbu
          #drill_width = inst.cell.each_shape(@layers['Via']).first.bbox.width*@layout.dbu
          drill_width = width/2
          inst.cell_inst.each_trans{|trans|
            segments << <<EOF + "\n"
(via
   (at #{(trans.disp.x*@layout.dbu+@offset_x).round(2)} #{(-(trans.disp.y)*@layout.dbu+@offset_y).round(2)})
       (size #{width}) (drill #{drill_width}) (layers "F.Cu" "B.Cu") (net "#{net_name}")
      	(uuid "#{SecureRandom.uuid}")
   )
EOF
          }
        elsif inst.cell.is_library_cell?
          #puts "Cell: #{inst.cell.name}"
          if ['pcont', 'psubcont', 'nsubcont'].include?(inst.cell.name.sub(/\$.*$/, ''))
            inst.cell_inst.each_trans{|trans|
              segments << generate_contact(inst.cell.name, trans*inst.cell.bbox, 'F.Fab')
            }
          else
            # inst.cell.shapes(@layers['F.Cu']).each{|shape|
            #  segments << generate_kicad_box(inst, shape.bbox, 'F.Cu', trans)
            # }
          end
        else
          #seg = convert_paths_and_cells_to_kicad_segments inst.cell, trans*inst.trans
          #segments << seg
        end 
      }  
      
      @layers.each_pair do |pcb_layer_name, layer|
        polygon = {}
        cell.shapes(layer).each{|shape|
          if shape.is_path?
            if @lvs_data
              #probe_point = shape.path.polygon.point_hull(1)/@rsf
              points = shape.path.each_point.to_a
              if points.size >= 2
                p0 = points[0]
                p1 = points[1]
                # 1番目のセグメントの中点を計算（骨格線の中心点）
                mid_x = ((p0.x + p1.x) / 2.0).round
                mid_y = ((p0.y + p1.y) / 2.0).round
                probe_point = RBA::Point.new(mid_x, mid_y)/@rsf
              else
                # 頂点が1つしかない場合はその点
                probe_point = points[0]/@rsf
              end
              net_name = @lvs_data.probe_net(@layers['F.Cu'] == layer ? @ml1.data : @ml2.data, probe_point) 
            else
              net_name = cell.is_top? ? (shape.property('net') || shape.property(1)) : nil
            end
            if shape.path.width > 10.0/@layout.dbu
              segments << generate_zone(polygon[net_name], trans*shape.polygon, net_name, pcb_layer_name)
            else
              #puts "Shape width for #{net_name} is: #{shape.path.width}"
              pads = complex_path_to_kicad_pads(trans*shape.path, net_name, pcb_layer_name) 
              segments << pads if pads
            end
          #end 
          elsif shape.is_box?
            if @lvs_data
              probe_point = shape.box.center/@rsf
              net_name = @lvs_data.probe_net(@layers['F.Cu'] == layer ? @ml1.data : @ml2.data, probe_point) 
            else
              net_name = cell.is_top? ? (shape.property('net') || shape.property(1)) : nil
            end
            # net_name = 'box'
            if net_name && polygon[net_name] # polygon with 4 points could be converted to box when saved and reload
              segments << generate_zone(polygon[net_name], trans*shape.polygon, net_name, pcb_layer_name)
            else
              segments << generate_net_rail_pad_for_BOX(trans*shape.box, pcb_layer_name, net_name)
            end
          elsif shape.is_polygon?
            if @lvs_data
              probe_point = get_probe_point_for_polygon(shape.polygon)/@rsf
              net_name = @lvs_data.probe_net(@layers['F.Cu'] == layer ? @ml1.data : @ml2.data, probe_point) 
            else
              net_name = cell.is_top? ? (shape.property('net') || shape.property(1)) : nil
            end
            if polygon[net_name] # shape.polygon is filled_polygon in zone
              segments << generate_zone(polygon[net_name], trans*shape.polygon, net_name, pcb_layer_name)
            else # trick to save polygon
              polygon[net_name] =  trans*shape.polygon
            end
          end
        }
      end
      segments
    end
    
    # Polygon 内の安全なプローブ点を取得する関数
    def get_probe_point_for_polygon(poly)
      return nil if poly.nil? || poly.num_points == 0

      margin = 5 # ズラす距離 (DBU単位)
      n = poly.num_points

      # 1. 各頂点において「内角の二等分線方向」へずらして inside? 判定
      (0...n).each do |i|
        p_prev = poly.point((i - 1) % n)
        p_curr = poly.point(i)
        p_next = poly.point((i + 1) % n)

        # 隣り合う2辺の単位ベクトルを計算
        v1_x = p_curr.x - p_prev.x
        v1_y = p_curr.y - p_prev.y
        len1 = Math.hypot(v1_x, v1_y)

        v2_x = p_next.x - p_curr.x
        v2_y = p_next.y - p_curr.y
        len2 = Math.hypot(v2_x, v2_y)

        next if len1 == 0 || len2 == 0

        # 頂点から内側に向かう方向ベクトル（辺の垂線方向の合成）
        # 反時計回り(CCW)のポリゴンを前提とした内向き法線ベクトル
        nx = -(v1_y / len1) - (v2_y / len2)
        ny =  (v1_x / len1) + (v2_x / len2)
        norm_len = Math.hypot(nx, ny)

        if norm_len > 0
          # 二等分線方向に margin (5 DBU) 進めた候補点
          cand_x = (p_curr.x + (nx / norm_len) * margin).round
          cand_y = (p_curr.y + (ny / norm_len) * margin).round
          candidate = RBA::Point.new(cand_x, cand_y)

          return candidate if poly.inside?(candidate)
        end
      end

      # 2. 上記で全滅した場合（特殊形状）、最初の頂点から 8 方向へ順にスキャン
      v0 = poly.point(0)
      offsets = [
        [margin, margin],   [-margin, margin], 
        [margin, -margin],  [-margin, -margin],
        [margin, 0],        [-margin, 0], 
        [0, margin],        [0, -margin]
      ]

      offsets.each do |ox, oy|
        candidate = RBA::Point.new(v0.x + ox, v0.y + oy)
        return candidate if poly.inside?(candidate)
      end

      # 3. それでも見つからない場合のフォールバック（BBox中心）
      poly.bbox.center
    end

    def annotate_lvs_properties(lvs_data) # created with gemini help but no longer used
      cross_ref = lvs_data.xref
      netlist = lvs_data.netlist

      rdb = RBA::ReportDatabase.new("LVS_Annotation_Result")
      rdb.description = "LVS Net and Ref Annotations"

      view = RBA::LayoutView.current
      cv = view ? view.active_cellview : nil

      if cv && cv.is_valid?
        rdb.original_file = cv.filename
        top_cell_name = cv.cell ? cv.cell.name : "TOP"
      else
        top_cell_name = lvs_data.original_top_cell ? lvs_data.original_top_cell.name : "TOP"
      end

      rdb_cell = rdb.create_cell(top_cell_name)
      cat_net = rdb.create_category("Net_Names")
      cat_ref = rdb.create_category("Schematic_Refs")

      # --- A. 回路図 Ref マッピング ---
      dev_to_sch_name_map = {}

      netlist.each_circuit do |circuit|
        cross_ref.each_device_pair(circuit) do |pair|
          dev_layout = pair.first
          dev_ref = pair.second
          next unless dev_layout && dev_ref

          name_layout = dev_layout.expanded_name.empty? ? dev_layout.name : dev_layout.expanded_name
          name_ref    = dev_ref.expanded_name.empty? ? dev_ref.name : dev_ref.expanded_name

          dev_to_sch_name_map[name_layout] = name_ref unless name_layout.empty?
          dev_to_sch_name_map[dev_layout.name] = name_ref unless dev_layout.name.empty?
        end
      end

      # --- B. マーカー生成 ---
      layer_indices = lvs_data.layer_indexes
      item_count = 0

      netlist.each_circuit do |circuit|
        # 1. ネット名
        circuit.each_net do |net|
          net_name = net.expanded_name.empty? ? net.name : net.expanded_name
          next if net_name.nil? || net_name.empty?

          sub_cat = rdb.create_category(cat_net, net_name)

          layer_indices.each do |ly_idx|
            layer_region = lvs_data.layer_by_index(ly_idx)
            next if layer_region.nil?

            net_region = lvs_data.shapes_of_net(net, layer_region)
            next if net_region.nil? || net_region.is_empty?

            net_region.each do |poly|
              item = rdb.create_item(rdb_cell, sub_cat)
              item.add_value(poly)
              item_count += 1
            end
          end
        end

        # 2. デバイス Ref 名
        circuit.each_device do |device|
          dev_name = device.expanded_name.empty? ? device.name : device.expanded_name
          sch_ref_name = dev_to_sch_name_map[dev_name] || dev_to_sch_name_map[device.name]
          next unless sch_ref_name

          sub_cat = rdb.create_category(cat_ref, sch_ref_name)
          dev_region = RBA::Region.new

          # 端子（Terminal）形状を取得して合成
          if device.device_class
            device.device_class.terminal_definitions.each do |term_def|
              begin
                t_ref = device.terminal_ref(term_def.id)
                next unless t_ref

                term_shapes = lvs_data.shapes_of_terminal(t_ref)
                if term_shapes.is_a?(Hash)
                  term_shapes.each_value do |reg|
                    dev_region += reg if reg.is_a?(RBA::Region) && !reg.is_empty?
                  end
                elsif term_shapes.is_a?(RBA::Region) && !term_shapes.is_empty?
                  dev_region += term_shapes
                end
              rescue
                # 個別端子の取得エラー時はスキップ
              end
            end
          end

          next if dev_region.is_empty?

          dev_region.each do |poly|
            item = rdb.create_item(rdb_cell, sub_cat)
            item.add_value(poly)
            item_count += 1
          end
        end
      end

      # --- C. 表示とファイル保存 ---
      if item_count > 0
        rdb_path = File.join(Dir.pwd, "lvs_annotation_result.lyrdb")
        rdb.save(rdb_path)

        if view
          rdb_id = view.add_rdb(rdb)
          cv_idx = view.active_cellview_index
          view.show_rdb(rdb_id, cv_idx >= 0 ? cv_idx : 0)
        end
      end
    end

    def extract_lvs_data_with_nets(lvsdb) # created by gemini but no longer used
      # 1. lvsdb が保持する Layout と Schematic のネットリストを取得
      netlist = lvsdb.netlist
      layout = lvsdb.internal_layout
      dbu = layout ? layout.dbu : 0.001

      # 2. lvsdb から比較を実行し、確実な CrossReference を生成
      # (lvsdb は RBA::LayoutVsSchematic のため compare が正当な API です)
      cross_ref = nil
      begin
        cross_ref = lvsdb.compare
      rescue => e
        # compare が呼べない、またはすでに完了している場合の安全処理
      end

      net_list = []
      device_data_list = []
      wire_segments = []
      zone_polygons = []

      netlist.each_circuit do |circuit|
        # ネットマップの作成
        net_map = {}
        circuit.each_net do |net|
          net_name = net.expanded_name
          net_name = net.name if net_name.empty?
          net_map[net] = { name: net_name, obj: net }
          net_list << net_name unless net_name.empty?
        end

        # 3. デバイスの抽出とリファレンス名の変換
        circuit.each_device do |device|
          # デフォルト（レイアウト側名: $1, $2 等）
          ref_name = device.expanded_name.empty? ? device.name : device.expanded_name

          # CrossReference が取得できている場合のみ照合
          if cross_ref && cross_ref.respond_to?(:device_pair_for_device)
            begin
              dev_pair = cross_ref.device_pair_for_device(device)
              if dev_pair
                sch_dev = (dev_pair.first == device) ? dev_pair.second : dev_pair.first
                if sch_dev
                  sch_name = sch_dev.expanded_name
                  sch_name = sch_dev.name if sch_name.empty?
                  ref_name = sch_name unless sch_name.empty?
                end
              end
            rescue => e
            end
          end

          device_class = device.device_class.name
          pos_x_mm = device.trans.disp.x * dbu
          pos_y_mm = device.trans.disp.y * dbu

          pins_nets = {}

          # ピン接続情報
          device.device_class.terminal_definitions.each do |term_def|
            term_name = term_def.name
            dev_term = device.net_for_terminal(term_def.id)
            target_name = "NC"

            if dev_term
              net_obj = dev_term.respond_to?(:net) ? dev_term.net : dev_term

              if net_obj && net_obj.is_a?(RBA::Net)
                net_name = net_obj.expanded_name
                net_name = net_obj.name if net_name.empty?

                if !net_name.empty?
                  target_name = net_name
                elsif net_map[net_obj]
                  target_name = net_map[net_obj][:name]
                else
                  c_id = net_obj.cluster_id rescue nil
                  matched = net_map.find do |n, info|
                    n == net_obj || (c_id && n.respond_to?(:cluster_id) && n.cluster_id == c_id)
                  end
                  target_name = matched[1][:name] if matched
                end
              end
            end

            pins_nets[term_name] = target_name
          end

          device_data_list << {
            ref:     ref_name,
            fp_name: device_class,
            x:       pos_x_mm,
            y:       pos_y_mm,
            pins:    pins_nets
          }
        end
      end

      # 4. 返却形式
      {
        nets:     net_list.uniq,
        devices:  device_data_list,
        segments: wire_segments,
        zones:    zone_polygons
      }
    end

    def map_klayout_layer_to_kicad(layer_num)
      case layer_num
      when 1 then "F.Cu"
      when 2 then "B.Cu"
      else "F.Cu"
      end
    end
    
  def parse_s_expression(str)
    tokens = str.scan(/[()]|"(?:[^"\\]|\\.)*"|[^\s()]+/ )
    stack = [[]]
    tokens.each do |token|
      case token
      when '('
        new_list = []
        stack.last << new_list
        stack << new_list
      when ')'
        stack.pop
      else
        val = token.start_with?('"') ? token[1...-1] : token
        stack.last << val
      end
    end
    stack.first.first
  end
  
  def write_footprint(file_path, cell_name, w, h, graphics, pads)
    s_expr =  "(footprint \"#{cell_name}\"\n"
    s_expr += "  (version 20240101)\n"
    s_expr += "  (generator \"KiCad_SXP_INV_Generator_Full_Fixed\")\n"
    s_expr += "  (layer \"F.Cu\")\n"
    s_expr += "  (descr \"Upper-level macro cell for Floorplan\")\n"
    s_expr += "  (fp_rect (start #{-w/2} #{-h/2}) (end #{w/2} #{h/2}) (stroke (width 0.1) (type solid)) (fill none) (layer \"F.Fab\"))\n"
    s_expr += graphics
    s_expr += pads
    s_expr += ")\n"
    File.write(file_path, s_expr)
  end
  
  def get_ext_net box, ext_cell_pins
    cx1, cy1, cx2, cy2 = box.map{|p| p/@layout.dbu}
    ext_cell_pins.each{|net, cx, cy, size|
      x1 = cx1 - size #/2 # size is VIA size, extension should be metal size =~ 2*size
      x2 = cx2 + size #/2
      y1 = cy1 - size #/2
      y2 = cy2 + size #/2
      #puts "check if #{net}(#{cx}, #{cy}) is inside #{[x1, y1, x2, y2]} ?"
      if x1 < cx && cx < x2 && y1 < cy && cy < y2
        puts "#{net}(#{cx}, #{cy}) is inside #{[x1, y1, x2, y2]} !"
        return net
      end
    }
    nil
  end
  
  def pcb_to_mod kicad_pcb_file, pad_number, ext_cell_pins
    unless File.exist?(kicad_pcb_file)
      puts "エラー: #{kicad_pcb_file} が見つかりません。"
      return
    end
    kicad_mod_file = File.basename(kicad_pcb_file).sub('.kicad_pcb', '.kicad_mod')
    pcb_content = File.read(kicad_pcb_file)

    parsed_pcb = parse_s_expression(pcb_content)
    return if parsed_pcb.nil?

    x_coords, y_coords, mos_data, segments = [], [], [], []
    ext_pads = []
    parsed_pcb.each do |node|
      next unless node.is_a?(Array)
      if node[0] == "footprint"
        if node[1] =~ /\S+:(\S+)/
        pcell_name = $1
        mos_x, mos_y, rot = 0.0, 0.0, ''
        polygons, pads = [], []
        node.each do |child|
          next unless child.is_a?(Array)
          if child[0] == "at"
            if child[3] == "90"
              puts child.inspect
              puts
            end
            mos_x = child[1].to_f
            mos_y = child[2].to_f   #  surprisingly 'at' appears twice in the foot print,
            #rot = (rot || child[3]) #  || avoids to set nil by the second 'at' whose child[3] is missing
            child[3] && rot = child[3]
          end
          polygons << child if child[0] == "fp_poly"
          pads << child if child[0] == "pad"
        end
        x_coords << mos_x; y_coords << mos_y
        mos_data << { name: pcell_name, x: mos_x, y: mos_y, rot: rot, polys: polygons, pads: pads }
        elsif node[1] == "Net_Rail_Pad_for_BOX"
          ext_pads << node[4]
        end
      elsif node[0] == "segment"
        s = node.find{|c| c.is_a?(Array) && c[0] == "start"}
        e = node.find{|c| c.is_a?(Array) && c[0] == "end"}
        width = node.find{|c| c[0] == "width"}
        layer = node.find{|c| c[0] == "layer"}
        net = node.find{|c| c[0] == 'net'}
        if s && e
          x_coords << s[1].to_f << e[1].to_f; y_coords << s[2].to_f << e[2].to_f
          segments << { x1: s[1].to_f, y1: s[2].to_f, x2: e[1].to_f, y2: e[2].to_f, 
                        width: width[1], layer: layer[1], net_name: net[1]}
        end
      elsif node[0] == "via"
        ext_pads << node
      end
    end

    if x_coords.empty?
      puts "エラー: 座標データを抽出できませんでした。"
      return
    end

    inv_cx = 0 # ((x_coords.min + x_coords.max) / 2.0).round(4)
    inv_cy = 0 # ((y_coords.min + y_coords.max) / 2.0).round(4)

    g_n = ''
    
    # macro_ports = { "IN" => [], "OUT" => [], "VDD" => [], "VSS" => [] }

    mos_data.each do |m|
      mos_x, mos_y, rot = m[:x], m[:y], m[:rot].to_f
      if m[:rot] == '90'
        puts [mos_x, mos_y, rot].inspect
      end
      m[:polys].each do |poly|
        pts_node = poly.find { |c| c.is_a?(Array) && c[0] == "pts" }
        layer_node = poly.find { |c| c.is_a?(Array) && c[0] == "layer" }
        layer = layer_node ? layer_node[1] : "F.SilkS"
        stroke_node = poly.find { |c| c.is_a?(Array) && c[0] == "stroke" }
        stroke_type = stroke_node ? (stroke_node.find { |c| c.is_a?(Array) && c[0] == "type" } ? stroke_node.find { |c| c.is_a?(Array) && c[0] == "type" }[1] : "solid") : "solid"
        fill_node = poly.find { |c| c.is_a?(Array) && c[0] == "fill" }
        fill_type = fill_node ? fill_node[1] : "none"
        next unless pts_node

        pt_n = ""
        pts_node.each do |xy|
          next unless xy.is_a?(Array) && xy[0] == "xy"
          #rx = (mos_x + xy[1].to_f - inv_cx).round(4)
          #ry = (mos_y + xy[2].to_f - inv_cy).round(4)
          x = xy[1].to_f
          y = xy[2].to_f
          rad = 2.0*Math::PI*(rot/360.0)
          xy1 = x*Math::cos(-rad) - y*Math::sin(-rad)
          xy2 = x*Math::sin(-rad) + y*Math::cos(-rad)
          if m[:rot] == '90'
            puts "#{xy.inspect} => #{[xy1, xy2]}"
          end
          rx = (mos_x + xy1 - inv_cx).round(4)
          ry = (mos_y + xy2 - inv_cy).round(4)
          pt_n   += " (xy #{rx} #{ry})"
        end

        unless pt_n.empty?
          s_stroke = stroke_type.include?("dash") ? "dash" : "solid"
          s_fill   = fill_type.include?("yes") ? "solid" : "none"
          poly_fmt = "  (fp_poly (pts%s) (stroke (width 0.05) (type #{s_stroke})) (fill #{s_fill}) (layer \"#{layer}\"))\n"
          g_n   += sprintf(poly_fmt, pt_n)
        end
      end

        # 💡 内部パッドの確実な座標回収処理
      m[:pads].each do |pad|
        pin_num = pad[1].to_s
        at_node = pad.find { |c| c.is_a?(Array) && c[0] == "at" }
        size_node = pad.find { |c| c[0] == "size"}
        next unless at_node
        x = at_node[1].to_f
        y = at_node[2].to_f
        rad = 2.0*Math::PI*(rot/360.0)
        xy1 = x*Math::cos(-rad) - y*Math::sin(-rad)
        xy2 = x*Math::sin(-rad) + y*Math::cos(-rad)           
        abs_pad_x = (mos_x + xy1).round(4)
        abs_pad_y = (mos_y + xy2).round(4)
       next if size_node[1] != size_node[2]
        g_n += "  (pad \"\" smd rect (at #{abs_pad_x} #{abs_pad_y}) (size #{size_node[1]} #{size_node[2]}) (layers \"F.Cu\"))\n"
      end

      lx = (mos_x - inv_cx).round(4)
      ly = (mos_y - inv_cy).round(4)
      txt_fmt = "  (fp_text user \"#{m[:name]}\" (at %s %s 0) (layer \"F.Fab\") (effects (font (size 0.5 0.5) (thickness 0.08))))\n"
      g_n   += sprintf(txt_fmt, lx, ly + 2.5)
    end

    segments.each do |seg|
      x1, y1 = (seg[:x1] - inv_cx).round(4), (seg[:y1] - inv_cy).round(4)
      x2, y2 = (seg[:x2] - inv_cx).round(4), (seg[:y2] - inv_cy).round(4)
      width = seg[:width].to_f
      layer = seg[:layer]
#      line_fmt = "  (fp_line (start %s %s) (end %s %s) (stroke (width #{width}) (type solid)) (layer \"#{layer}\"))\n"
#      g_n   += sprintf(line_fmt, rx1, ry1, rx2, ry2)
      if x1 == x2
        box = [x1-width/2, y1, x2+width/2, y2]
        net_name = get_ext_net(box, ext_cell_pins) || seg[:net_name]
        pad_num = pad_number[net_name]
        g_n += "  (pad \"#{pad_num}\" smd rect (at #{x1} #{(y1+y2)/2}) (size #{width} #{(y2-y1).abs}) (layers \"F.Cu\"))\n"
      elsif y1 == y2  
        box = [x1, y1-width/2, x2, y2+width/2]
        net_name = get_ext_net(box, ext_cell_pins) || seg[:net_name]
        pad_num = pad_number[net_name]
        g_n += "  (pad \"#{pad_num}\" smd rect (at #{(x1+x2)/2} #{y1}) (size #{(x2-x1).abs} #{width}) (layers \"F.Cu\"))\n"
     end
    end
    
    ext_pads.each{|pad|
      size_node = pad.find { |c| c[0] == 'size' }
      at_node = pad.find { |c| c.is_a?(Array) && c[0] == "at" }
      cx = at_node[1].to_f.round(4)
      cy = at_node[2].to_f.round(4)
      w, h = size_node[1].to_f, size_node[2].to_f
      drill_node = pad.find { |c| c[0] == 'drill' }
      net = pad.find { |c| c[0] == 'net' }
      if drill_node
        box = [cx - w/2, cy - w/2, cx + w/2, cy + w/2]
        net_name = get_ext_net(box, ext_cell_pins) || net[1]
        pad_num = pad_number[net_name]
        g_n += "  (pad \"#{pad_num}\" thru_hole circle (at #{cx} #{cy}) (size #{w} #{w}) (drill #{drill_node[1]}) (layers \"*.Cu\" \"*.Mask\"))\n"
      else
        box = [cx - w/2, cy - h/2, cx + w/2, cy + h/2]
        net_name = get_ext_net(box, ext_cell_pins) || net[1]
        pad_num = pad_number[net_name]
        g_n += "  (pad \"#{pad_num}\" smd rect (at #{cx} #{cy}) (size #{w} #{h}) (layers \"F.Cu\" \"F.Paste\" \"F.Mask\"))\n"
      end
    } 
    inv_w = inv_h = 0 
    pads_n = '' # ignore pads    
    write_footprint("#{@pretty_dir}/#{kicad_mod_file}", kicad_mod_file.sub('.kicad_mod', ''), inv_w, inv_h, g_n, pads_n)

    puts "● 成功: マクロ #{kicad_mod_file} を生成しました！"
  end
  end

  def self::gds_to_pcb(lvs_data=nil, ml1=nil, ml2=nil, rsf=1.0, pads_file=nil)
    include RBA
    include MinedaPCellCommonModule
    mw = Application.instance.main_window
    view = mw.current_view
    if view
      layout = view.active_cellview.layout
      top_cell = view.active_cellview.cell
    #  top_cell = layout.cell("TOP") || layout.create_cell("TOP")
    else
      layout = Layout.new
      layout.dbu = 0.001
      top_cell = layout.create_cell(gds_file)
    end
    fp_lib_table_file = top_cell.property('fp-lib-table')
    if fp_lib_table_file && File.exist?(fp_lib_table_file)
      require 'sxp'
      fp_lib_table = File.read(fp_lib_table_file)
      puts 'fp_lib_table:', fp_lib_table.inspect
      flt = SXP.read(fp_lib_table)
      lib = flt.assoc(:lib)
      pretty_lib = lib.assoc(:name)[1]
      pretty_dir = lib.assoc(:uri)[1]
    else
      pretty_lib = top_cell.property('pretty_lib')
      pretty_dir = top_cell.property('pretty_dir')
      if pretty_lib.nil?
        pretty_dir = File.dirname(view.active_cellview.filename)
        pretty_lib = File.basename(pretty_dir).sub(File.extname(pretty_dir), '')
      end
    end
    puts "Execute GDS to PCB conversion at pretty_dir=#{pretty_dir}"
    filename = view.active_cellview.filename 
    # pcb_file = File.join(File.dirname(filename), File.basename(filename).sub(File.extname(filename), '') + '.kicad_pcb')
    mpc = MinedaPCellCommon.new
    mpc.set_technology(view ? view.active_cellview.technology : "")
    mpc.set_layer_index
    layers = {}
    begin
      layers["F.Cu"] = layout.layer(mpc.get_layer_index('ML1', false), 0)
      layers["B.Cu"] = layout.layer(mpc.get_layer_index('ML2', false), 0)
      layers["Via"]  = layout.layer(mpc.get_layer_index('VIA1', false), 0)
      layers["TEXT"] = layout.layer(mpc.get_layer_index('TEXT', false), 0)
      layers["CNT"] = layout.layer(mpc.get_layer_index('CNT', false), 0)
      layers["DIFF"] = layout.layer(mpc.get_layer_index('DIFF', false), 0)
      layers["Parea"] = layout.layer(mpc.get_layer_index('Parea', false), 0)
      layers["Narea"] = layout.layer(mpc.get_layer_index('Narea', false), 0)
    rescue => e
      puts "Layer setup error: #{e.message}"
      exit
    end
    pcell_lib = ('PCells_' + view.active_cellview.technology).sub('PCells_OpenRule1um', 'PCells')
    #library = Library.library_by_name(pcell_lib) || raise("Library '#{pcell_lib}' not found")
    kc = KiCadGenerator.new layout, pretty_dir, pretty_lib, layers, lvs_data, ml1, ml2, rsf, pads_file

    #pads_file = File.join(File.dirname(filename), File.basename(filename).sub(File.extname(filename), '') + '_pads.yaml')
    kicad_elements, segments = kc.convert_cell_to_kicad_footprint top_cell, Trans::R0
    #Dir.chdir(pretty_dir){
    #  kc.generate_mirrorY_footprints
    #}
  end  
end
