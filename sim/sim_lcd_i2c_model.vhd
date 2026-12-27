-- ============================================================================
-- SADECE SIMULASYON ICINDIR (tb_i2c_lcd, tb_full_system)
--
-- PCF8574 (I2C adresi 0x27) + HD44780 16x2 LCD modeli.
-- I2C hattini dinler, ACK verir ve LCD'de gorunecek yaziyi line1/line2'ye yazar.
-- Baglanti (LAYOUT 0): RS=P0 RW=P1 EN=P2 arka isik=P3 veri=P4..P7
--
-- Zamanlama siniri ihlallerinde "I2C/LCD MODEL" ile baslayan hata basar ve
-- err_count'u artirir.
-- ============================================================================
library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

entity sim_lcd_i2c_model is
    Port (
        SDA       : inout STD_LOGIC;
        SCL       : in    STD_LOGIC;
        present   : in    STD_LOGIC;             -- '0' = LCD takili degil (ACK yok)
        line1     : out   STRING(1 to 16);
        line2     : out   STRING(1 to 16);
        backlight : out   STD_LOGIC;
        disp_on   : out   STD_LOGIC;
        i2c_bytes : out   INTEGER;               -- ACK verilen veri byte'i sayisi
        cmd_count : out   INTEGER;               -- LCD'ye gelen komut sayisi
        cmd_value : out   STD_LOGIC_VECTOR(7 downto 0);
        err_count : out   INTEGER
    );
end sim_lcd_i2c_model;

architecture sim of sim_lcd_i2c_model is

    constant I2C_ADDR_W : STD_LOGIC_VECTOR(7 downto 0) := x"4E"; -- 0x27 + yazma

    signal sda_i, scl_i : STD_LOGIC := '1';
    signal sda_drv      : STD_LOGIC := 'Z';

    signal pcf_out    : STD_LOGIC_VECTOR(7 downto 0) := (others => '1');
    signal byte_total : INTEGER := 0;
    signal i2c_err    : INTEGER := 0;
    signal lcd_err    : INTEGER := 0;

begin

    sda_i <= To_X01(SDA);
    scl_i <= To_X01(SCL);
    SDA   <= sda_drv;

    i2c_bytes <= byte_total;
    err_count <= i2c_err + lcd_err;
    backlight <= pcf_out(3);

    ----------------------------------------------------------------------------
    -- I2C slave (standart mod, 100 kHz sinirlari)
    ----------------------------------------------------------------------------
    i2c_slave : process(sda_i, scl_i)
        variable active    : BOOLEAN := false;
        variable is_addr   : BOOLEAN := true;
        variable addressed : BOOLEAN := false;
        variable bits      : INTEGER := 0;
        variable sh        : STD_LOGIC_VECTOR(7 downto 0) := (others => '0');
        variable t_rise    : TIME := 0 ns;
        variable t_fall    : TIME := 0 ns;
        variable t_sda     : TIME := 0 ns;
        variable t_start   : TIME := 0 ns;

        procedure fail(msg : STRING) is
        begin
            report "I2C/LCD MODEL: " & msg severity error;
            i2c_err <= i2c_err + 1;
        end procedure;
    begin
        if sda_i'event and scl_i = '1' and not scl_i'event then
            if sda_i = '0' then                                   -- START
                if active and bits > 1 then
                    fail("byte ortasinda START");
                end if;
                active    := true;
                is_addr   := true;
                addressed := false;
                bits      := 0;
                t_start   := now;
            elsif sda_i = '1' and active then                     -- STOP
                if bits > 1 then
                    fail("byte ortasinda STOP (SCL yuksekken SDA degisti)");
                end if;
                if now - t_rise < 4 us then
                    fail("STOP kurulum suresi < 4 us");
                end if;
                active := false;
            end if;
        end if;

        if scl_i'event and scl_i = '1' then
            if active then
                if now - t_fall < 4700 ns then
                    fail("SCL dusuk suresi < 4.7 us");
                end if;
                if now - t_sda < 250 ns then
                    fail("SDA kurulum suresi < 250 ns");
                end if;
                if bits < 8 then
                    sh := sh(6 downto 0) & sda_i;
                end if;
                bits := bits + 1;
            end if;
            t_rise := now;
        end if;

        if scl_i'event and scl_i = '0' then
            if active then
                if t_rise > t_start and now - t_rise < 4 us then
                    fail("SCL yuksek suresi < 4 us");
                end if;
                if now - t_start < 4 us then
                    fail("START tutma suresi < 4 us");
                end if;

                if bits = 8 then
                    if is_addr then
                        addressed := (sh = I2C_ADDR_W) and present = '1';
                        if sh /= I2C_ADDR_W then
                            fail("yanlis I2C adresi");
                        end if;
                    end if;
                    if addressed then
                        sda_drv <= '0' after 300 ns;              -- ACK
                        if not is_addr then
                            pcf_out    <= sh;
                            byte_total <= byte_total + 1;
                        end if;
                    end if;
                elsif bits = 9 then
                    sda_drv <= 'Z' after 300 ns;
                    is_addr := false;
                    bits    := 0;
                end if;
            end if;
            t_fall := now;
        end if;

        if sda_i'event then
            t_sda := now;
        end if;
    end process;

    ----------------------------------------------------------------------------
    -- HD44780
    ----------------------------------------------------------------------------
    lcd : process(pcf_out)
        variable prev    : STD_LOGIC_VECTOR(7 downto 0) := (others => '1');
        variable mode4   : BOOLEAN := false;      -- guc verilince 8 bit mod
        variable half    : BOOLEAN := false;
        variable hi      : STD_LOGIC_VECTOR(3 downto 0) := "0000";
        variable value   : STD_LOGIC_VECTOR(7 downto 0);
        variable full    : BOOLEAN;
        variable rs      : STD_LOGIC;
        variable addr    : INTEGER range 0 to 127 := 0;
        variable l1, l2  : STRING(1 to 16) := (others => ' ');
        variable busy_to : TIME := 0 ns;
        variable first   : BOOLEAN := true;
        variable n_cmd   : INTEGER := 0;

        procedure fail(msg : STRING) is
        begin
            report "I2C/LCD MODEL: " & msg severity error;
            lcd_err <= lcd_err + 1;
        end procedure;
    begin
        -- LCD veriyi EN'in dusen kenarinda alir. RW = 1 ise yazma degildir;
        -- PCF8574 acilista tum cikislari 1 yaptigi icin ilk dusen kenar boyledir.
        if prev(2) = '1' and prev(1) = '0' and pcf_out(2) = '0' then

            rs := prev(0);

            if pcf_out(7 downto 4) /= prev(7 downto 4)
               or pcf_out(0) /= prev(0) then
                fail("EN duserken RS/veri degisti");
            end if;

            full := true;
            if not mode4 then
                value := pcf_out(7 downto 4) & "0000";
            elsif not half then
                hi   := pcf_out(7 downto 4);
                half := true;
                full := false;
            else
                value := hi & pcf_out(7 downto 4);
                half  := false;
            end if;

            if full then
                if now < busy_to then
                    fail("LCD mesgulken yeni komut/veri geldi");
                end if;
                busy_to := now + 37 us;

                if rs = '1' then
                    if addr < 16 then
                        l1(addr + 1) := CHARACTER'VAL(TO_INTEGER(UNSIGNED(value)));
                    elsif addr >= 64 and addr < 80 then
                        l2(addr - 63) := CHARACTER'VAL(TO_INTEGER(UNSIGNED(value)));
                    end if;
                    addr := (addr + 1) mod 128;
                else
                    n_cmd := n_cmd + 1;
                    if value(7) = '1' then                        -- DDRAM adresi
                        addr := TO_INTEGER(UNSIGNED(value(6 downto 0)));
                    elsif value(6) = '1' then
                        null;                                     -- CGRAM
                    elsif value(5) = '1' then                     -- Function set
                        mode4 := value(4) = '0';
                        half  := false;
                        if first then
                            busy_to := now + 4100 us;
                            first   := false;
                        end if;
                    elsif value(4) = '1' then
                        null;                                     -- Shift
                    elsif value(3) = '1' then                     -- Display on/off
                        disp_on <= value(2);
                    elsif value(2) = '1' then
                        null;                                     -- Entry mode
                    else                                          -- Clear / Home
                        if value(1) = '0' then
                            l1 := (others => ' ');
                            l2 := (others => ' ');
                        end if;
                        addr    := 0;
                        busy_to := now + 1520 us;
                    end if;
                    cmd_value <= value;
                    cmd_count <= n_cmd;
                end if;
            end if;
        end if;

        prev := pcf_out;

        if n_cmd = 0 then
            cmd_count <= 0;
            cmd_value <= x"00";
            disp_on   <= '0';
        end if;
        line1 <= l1;
        line2 <= l2;
    end process;

end sim;
