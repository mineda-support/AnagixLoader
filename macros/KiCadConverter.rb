# $autorun
# coding: utf-8
module KiCadConverter
  class KiCadGenerator
    include RBA
    #include MinedaKicadModule
    #include MinedaCommon
    #include MinedaPCellCommonModule
    require 'securerandom'
    require 'json'
    
    TARGET_CENTER_X = 150.0  # A4枠(297x210)のほぼ中央
    TARGET_CENTER_Y = 100.0  # A4枠(297x210)のほぼ中央
    SCALE = 1 # 200.0 
    
    def initialize source, layout, pretty_dir, pretty_lib, layers, lvs_data, ml1, ml2, rsf=1.0, pads_file=nil
      @layout = layout
      @pretty_dir = pretty_dir
      @pretty_lib = pretty_lib
      @layers = layers
      @offset_x = 0.0
      @offset_y = 0.0
      @subckt_pin_positions = {}
      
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
        pins_file_name = File.basename(source.path).sub(File.extname(source.path), '.pins.txt')
        pins_file=File.join(pretty_dir, 'lvs_work', pins_file_name)
        puts "pins_file: #{pins_file}"
        if File.exist?(pins_file)
          @subckt_pins = JSON.load File.read(pins_file)
          puts "=> @subckt_pins = #{@subckt_pins.inspect}"
        end        
      else
=begin
        #pins_file_name = source.name + '_pins.JSON'
        pins_file_name = 'TOP_pins.JSON'
        pins_file = File.join(File.dirname(pretty_dir), pins_file_name)  
        # totally useless to receive pins_file generated from schematic      
        if File.exist?(pins_file)
          sp = JSON.load File.read(pins_file)
          @subckt_pins = {}
          sp.each_pair{|s, p|
            p.each{|a|
              @subckt_pins[s] ||= []
              @subckt_pins[s] << a[0]
              @subckt_pin_positions[s] ||= []
              @subckt_pin_positions[s] << a
            }
          }
        end
=end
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
            #line.sub! /\)\) *$/, ") (net \"#{net_name}\"))" # this does not work with Autoplace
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
    
    def convert_cell_to_kicad_footprint cell, trans = Trans::R0, recreate_footprint = false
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
            kicad_cell_name = generate_cell_footprint(inst.cell, recreate_footprint)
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
            refs[kicad_cell_name] = convert_cell_to_kicad_footprint inst.cell, trans*inst.trans, recreate_footprint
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
        puts "set kicad_elements[inst.property('name') || name}] for #{kicad_cell_name}"
        kicad_elements[inst.property('name') || name] = [(inst.trans.disp.x*@layout.dbu).round(6), (-(inst.trans.disp.y)*@layout.dbu).round(6), 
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

def get_cell_pins_from_reference_terminals(cell, power_high: %w[VDD VCC VDDA VDDIO VPWR], power_low: %w[VSS GND DGND AGND VGND])
      layout = cell.layout

      find_layer_idx = lambda do |candidates|
        candidates.each do |name|
          return @layers[name] if @layers.key?(name) && @layers[name]
        end
        matched_key = @layers.keys.find { |k| candidates.any? { |c| k.to_s.casecmp(c).zero? } }
        matched_key ? @layers[matched_key] : nil
      end

      l_cnt   = find_layer_idx.call(%w[CNT])
      l_parea = find_layer_idx.call(%w[Parea])
      l_narea = find_layer_idx.call(%w[Narea])
      l_via   = find_layer_idx.call(%w[Via VIA VIA1 VIA2 V1 V2])

      high_power_re = /\A(#{power_high.map { |s| Regexp.escape(s) }.join('|')})\z/i
      low_power_re  = /\A(#{power_low.map  { |s| Regexp.escape(s) }.join('|')})\z/i
      power_pin_re  = Regexp.union(high_power_re, low_power_re)
      output_pin_pattern = /\A(YB|Y|QB|Q|OUT)\z/i

      dss       = RBA::DeepShapeStore.new
      cnt_all   = l_cnt   ? RBA::Region.new(cell.begin_shapes_rec(l_cnt), dss)   : RBA::Region.new
      parea_all = l_parea ? RBA::Region.new(cell.begin_shapes_rec(l_parea), dss) : RBA::Region.new
      narea_all = l_narea ? RBA::Region.new(cell.begin_shapes_rec(l_narea), dss) : RBA::Region.new
      via_all   = l_via   ? RBA::Region.new(cell.begin_shapes_rec(l_via), dss)   : RBA::Region.new

      high_cnt_candidates = cnt_all.inside(narea_all)
      low_cnt_candidates  = cnt_all.inside(parea_all)
      rail_cnt_all        = high_cnt_candidates | low_cnt_candidates
      signal_cnt_all      = cnt_all - rail_cnt_all

      ext_cell_pins = []
      placed = {}
      used_coords = {}
      input_stack_index = 0

      target_names = [cell.name, cell.name.upcase, cell.name.downcase, ".#{cell.name}", ".#{cell.name.upcase}"].uniq
      cp = nil
      @lvs_data.xref.each_circuit_pair do |c|
        next unless c.status.to_s == "Match"
        c_first  = c.first ? c.first.name.to_s : ""
        c_second = c.second ? c.second.name.to_s : ""
        if target_names.include?(c_first) || target_names.include?(c_second)
          cp = c
          break
        end
      end

      if cp.nil?
        puts "WARN: No matched circuit pair found for cell=#{cell.name}"
        return ext_cell_pins
      end

      net_pairs = []
      @lvs_data.xref.each_net_pair(cp) do |np|
        next unless np.status.to_s == "Match"
        next if np.first.nil? || np.second.nil?
        net_pairs << np
      end

      # 処理順: 1) 電源系 2) 入力ピン（アルファベット順） 3) 出力ピン
      net_pairs.sort_by! do |np|
        name = np.second.expanded_name.to_s
        case name
        when power_pin_re       then [0, name.upcase]
        when output_pin_pattern then [2, name.upcase]
        else                         [1, name.upcase]
        end
      end

      net_pairs.each do |np|
        layout_net = np.first
        ref_name   = np.second.expanded_name.to_s
        next if ref_name.empty? || placed[ref_name.upcase]

        is_power  = (ref_name =~ power_pin_re)
        is_output = (ref_name =~ output_pin_pattern)

        # 自動生成内部ネット名（N123 / NET123 / $1 等）のみ除外
        next if !is_power && !is_output && ref_name =~ /\A(N\d+|NET\d+|\$\d+)\z/i

        term_centers = []
        term_reg = RBA::Region.new
        layout_net.each_terminal do |term|
          t_shapes = @lvs_data.shapes_of_terminal(term)
          next if t_shapes.nil?
          if t_shapes.is_a?(RBA::Region) && !t_shapes.is_empty?
            term_reg |= t_shapes
            c = t_shapes.bbox.center
            term_centers << [c.x, c.y]
          elsif t_shapes.respond_to?(:values)
            t_shapes.values.each do |r|
              next unless r.is_a?(RBA::Region) && !r.is_empty?
              term_reg |= r
              c = r.bbox.center
              term_centers << [c.x, c.y]
            end
          end
        end

        direct_cnt = @lvs_data.shapes_of_net(layout_net, cnt_all)
        direct_via = via_all.is_empty? ? RBA::Region.new : @lvs_data.shapes_of_net(layout_net, via_all)

        net_cnt_reg = if is_output && !direct_via.is_empty?
                        direct_via
                      else
                        direct_cnt
                      end

        if net_cnt_reg.is_empty? && !term_reg.is_empty?
          if is_output && !via_all.is_empty?
            near_via = via_all.interacting(term_reg.sized(4000))
            net_cnt_reg = near_via unless near_via.is_empty?
          end
          if net_cnt_reg.is_empty?
            base_pool = case ref_name
                        when high_power_re then high_cnt_candidates
                        when low_power_re  then low_cnt_candidates
                        else signal_cnt_all
                        end
            net_cnt_reg = base_pool.interacting(term_reg.sized(2200))
          end
        end

        target_cnt_region = case ref_name
                            when high_power_re
                              reg = net_cnt_reg & high_cnt_candidates
                              reg.is_empty? ? high_cnt_candidates : reg
                            when low_power_re
                              reg = net_cnt_reg & low_cnt_candidates
                              reg.is_empty? ? low_cnt_candidates : reg
                            when output_pin_pattern
                              if !net_cnt_reg.is_empty?
                                net_cnt_reg
                              elsif !via_all.is_empty?
                                via_all
                              else
                                signal_cnt_all
                              end
                            else
                              reg = net_cnt_reg - rail_cnt_all
                              reg.is_empty? ? signal_cnt_all : reg
                            end

        flat_reg = target_cnt_region.dup
        flat_reg.flatten

        if !flat_reg.is_empty?
          polys = flat_reg.each.to_a.sort_by do |p|
            c = p.bbox.center
            if !term_centers.empty?
              min_d2 = term_centers.map { |tx, ty| (c.x - tx) * (c.x - tx) + (c.y - ty) * (c.y - ty) }.min
              [min_d2, p.bbox.bottom, p.bbox.left]
            else
              [0, p.bbox.bottom, p.bbox.left]
            end
          end

          chosen_poly = polys.find do |p|
            c = p.bbox.center
            !used_coords[[c.x, -c.y]]
          end
          fallback_used = chosen_poly.nil?
          chosen_poly ||= polys.first

          box = chosen_poly.bbox
          center = box.center
          pin_x = center.x
          pin_y = -center.y

          if !is_power && !is_output
            if fallback_used || used_coords[[pin_x, pin_y]]
              pin_y = pin_y - (input_stack_index * 1800)
              input_stack_index += 1
            end
          end

          puts "#{ref_name} found! box at @[#{pin_x}, #{pin_y}] (#{box.width}x#{box.height})"
          ext_cell_pins << [ref_name, pin_x, pin_y, box.width]
          placed[ref_name.upcase] = true
          used_coords[[pin_x, pin_y]] = true
        elsif !term_centers.empty?
          tx, ty = term_centers.first
          pin_x = tx
          pin_y = -ty
          puts "#{ref_name} found from terminal! @[#{pin_x}, #{pin_y}]"
          ext_cell_pins << [ref_name, pin_x, pin_y, 1000]
          placed[ref_name.upcase] = true
          used_coords[[pin_x, pin_y]] = true
        else
          puts "WARN: No CNT/VIA found for #{ref_name}"
        end
      end

      puts "ext_cell_pins = #{ext_cell_pins}"
      ext_cell_pins
    end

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
    
    def generate_cell_footprint cell, recreate_footprint=false
      footprint_name = cell.name
      kicad_mod_path = File.join(@pretty_dir, "#{footprint_name}.kicad_mod")
      return  footprint_name if recreate_footprint==false && File.exist?(kicad_mod_path)
      @kicad = ''
      if pins = @subckt_pin_positions[cell.name]
        pins.each_with_index{|p, i|
          name, x, y, w = p
          if @kicad 
            pad_num = @subckt_pins[cell.name].index(name) + 1
            wid = 1
            @kicad << "  (pad \"#{pad_num}\" thru_hole circle (at #{x} #{y}) (size #{wid} #{wid}) (drill #{wid/2}) (layers \"F.Cu\" \"B.Cu\" \"F.Mask\" \"B.Mask\"))\n"
          end
        }
      else
        pins = extract_cell_pins(cell)
        if pins.size == 0
          puts "#{cell.name} footprint is not generated"
          return nil
        end
        pins.each_with_index{|p, i|
          name, x, y, w = p
          if @kicad
            # CNTボックスの右端（x + w/2）から少し右へオフセットし、左揃え（justify left）で重なりを防止
            label_x_dbu = x + w * 0.75
            label_x_mm  = label_x_dbu * @layout.dbu
            label_y_mm  = y * @layout.dbu
            pad_num = @subckt_pins ? (@subckt_pins[cell.name]||@subckt_pins[cell.name.upcase]).index(name) + 1 : nil
            wid = w*@layout.dbu
            @kicad << "  (pad \"#{pad_num}\" thru_hole circle (at #{x*@layout.dbu} #{y*@layout.dbu}) (size #{wid} #{wid}) (drill #{wid/2}) (layers \"F.Cu\" \"B.Cu\" \"F.Mask\" \"B.Mask\"))\n"
          end
        }
      end
      @kicad &&  @kicad << generate_box(cell.name, cell.bbox, 'B.SilkS')
      s_expr =  "(footprint \"#{footprint_name}\"\n"
      s_expr += "  (version 20240101)\n"
      s_expr += "  (generator \"KLayout_Ruby_Script\")\n"
      s_expr += "  (layer \"F.Cu\")\n"
      s_expr += "  (descr \"Generated automatically from KLayout PCell\")\n"
      # デフォルトの参照符号（Reference）と値（Value）のテキスト配置
      s_expr += "  (fp_text reference \"REF**\" (at 2.5 -2) (layer \"F.Fab\") (effects (font (size 2.5 2.5) (thickness 0.15))))\n"
      s_expr += "  (fp_text value \"#{footprint_name}\" (at 2.5 -10) (layer \"F.SilkS\") (effects (font (size 2.5 2.5) (thickness 0.15))))\n"
      s_expr += "#{@kicad})\n"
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
      pts = []
      poly.each_point_hull { |pt| pts << pt }
      n = pts.size
      return nil if n == 0

      # 1. 各頂点において「内角の二等分線方向」へずらして inside? 判定
      (0...n).each do |i|
        p_prev = pts[(i - 1) % n]
        p_curr = pts[i]
        p_next = pts[(i + 1) % n]

        # 隣り合う2辺の単位ベクトルを計算
        v1_x = p_curr.x - p_prev.x
        v1_y = p_curr.y - p_prev.y
        len1 = Math.hypot(v1_x, v1_y)
        next if len1 == 0

        v2_x = p_next.x - p_curr.x
        v2_y = p_next.y - p_curr.y
        len2 = Math.hypot(v2_x, v2_y)
        next if len2 == 0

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
      v0 = pts[0]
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
        g_n += "  (pad \"#{pad_num}\" thru_hole circle (at #{cx} #{cy}) (size #{w} #{w}) (drill #{drill_node[1]}) (layers \"F.Cu\" \"B.Cu\" \"F.Mask\" \"B.Mask\"))\n"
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

  def self::gds_to_pcb(source, lvs_data=nil, ml1=nil, ml2=nil, rsf=1.0, pads_file=nil, recreate_footprint=false)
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
    kc = KiCadGenerator.new source||top_cell, layout, pretty_dir, pretty_lib, layers, lvs_data, ml1, ml2, rsf, pads_file

    #pads_file = File.join(File.dirname(filename), File.basename(filename).sub(File.extname(filename), '') + '_pads.yaml')
    kicad_elements, segments = kc.convert_cell_to_kicad_footprint top_cell, Trans::R0, recreate_footprint
   #Dir.chdir(pretty_dir){
    #  kc.generate_mirrorY_footprints
    #}
  end  
end
