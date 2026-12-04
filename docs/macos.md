# macOS InputMethodKit — bản thử nghiệm

Adapter Objective-C++ dùng engine C++ riêng cho mỗi input context, không phụ
thuộc Qt. Settings ghi JSON dùng chung; adapter đọc bằng Foundation. Phím chuyển
V/E chỉ được xử lý khi nguồn nhập VNInput đang được chọn. Build hiện yêu cầu macOS
14 trở lên; bundle cài cục bộ ký ad-hoc, chưa notarize để phát hành.

Core, Qt và mock IMK client đã qua kiểm thử tự động. Bài kiểm tra nhập liệu vào
NSTextView thật chưa đạt: sự kiện tổng hợp cho ra `tiees`, chưa xác định chắc chắn
đó là giới hạn của bộ kiểm tra hay adapter. Chưa coi đây là bản ổn định để dùng
hằng ngày. Không dùng lại mã OpenKey.

## Nguồn nhập bị xám / chuyển về ABC

### Log vận hành luôn bật trong tiến trình IME

`~/Library/Logs/VNInput/diagnostics.jsonl` lưu JSON theo dòng, có timestamp UTC
và PID. Xoay vòng ở 1 MiB, giữ file hiện tại cùng `.1` và `.2`; thư mục quyền
0700, file 0600. Chỉ tiến trình IME khởi tạo log; Gõ thử và bài test không ghi
vào log người dùng. Không lưu ký tự gõ, mã phím, chuỗi composition, URL, tên
tài liệu hay nội dung/description của exception. `appID` là bundle ID của app
đang focus, không phải tiêu đề cửa sổ.
`appPID` giúp đối chiếu client trong system log, nhất là khi nhiều tiến trình
cùng bundle ID. `app_changed` và `enabled_sources_changed` lấy mẫu ngay khi
đổi app/danh sách nguồn. `process_start` còn ghi build stamp và phiên bản OS.
Secure input là trạng thái toàn cục; app đang focus không nhất thiết là app
đã bật nó. `secureInputPIDHint` và `secureInputAppIDHint` là gợi ý từ
`IOConsoleUsers` của phiên console. macOS có thể quy PID này cho app khác với
app đã bật Secure Input; không dùng nó làm bằng chứng duy nhất để kết thúc app.
PID 0 nghĩa là phiên console không báo PID hợp lệ; `secureInputSessionProbe`
`unavailable` nghĩa là không đọc được phiên, không đồng nghĩa Secure Input tắt.
Không lưu tên tài khoản hay các thuộc tính registry khác. Log chưa đo được
`allowedInputSourceLocales` của app đích.

- `process_start`, `server_ready`, `server_start_failed`, `run_loop_exit`: vòng đời.
- `state`: nguồn nhập hiện tại, trạng thái TIS, secure input, V/E hiệu lực,
  phương pháp gõ; ghi khi thay đổi/notification và kiểm tra lại mỗi giây.
- `heartbeat`: mỗi 60 giây trên hàng đợi riêng; đếm tổng callback, lỗi client,
  activation/deactivation. `sampleAgeSeconds` là tuổi của trạng thái lấy trên
  luồng chính, `phase` là thao tác client đang chờ. Nhịp còn chạy nhưng tuổi
  mẫu tăng cao gợi ý luồng chính đang kẹt; đây chưa phải kết luận nguyên nhân.
- `workspace_event`: sleep/wake và session active/inactive.
- `controller_*`, `composition_commit_requested`, `inline_context_lost`,
  `client_failure`, `settings_unreadable/recovered`: vòng đời context và lỗi
  giao tiếp/cấu hình; chỉ ghi nhãn cố định, không ghi dữ liệu đầu vào.

Log không ép đổi nguồn nhập, khởi động lại tiến trình hay tắt secure input.
`availability.jsonl` giữ riêng state/heartbeat, vòng đời tiến trình và lỗi
client, cùng giới hạn 1 MiB × 3 file, để callback controller không đẩy mất
dấu vết nguồn nhập. Collector thu cả hai bộ file. Nếu CLI trạng thái bị xóa
hoặc treo, collector vẫn giữ log và ghi rõ trạng thái chưa lấy được.
Nếu toàn bộ tiến trình dừng, logger cũng dừng: cần đối chiếu khoảng trống/PID
mới với system log, không suy luận mỗi khoảng trống đều là crash.
Lỗi hồi phục sau vài phút vẫn để lại các dòng trước/sau và nhịp hoạt động.

Khi cần lấy snapshot và log kết nối IMK của 30 phút gần nhất:
`python3 scripts/collect-macos-diagnostics.py`. Script chỉ tạo bản chụp cục bộ
trong `~/Library/Logs/VNInput/incident-…`, gồm 3 file log vận hành, trạng thái
nguồn nhập, các PID liên quan và các thông báo lỗi kết nối đã lọc từ system
log. Nó không gửi dữ liệu đi đâu. Nên lấy log trước khi restart ứng dụng để
giữ nguyên dấu vết; khi báo lỗi, kèm thời điểm và app đang gõ.

Xác minh ngày 2026-10-12: 6/6 bài test đạt, gồm kiểm tra xoay vòng, JSON,
quyền file, lọc metadata và từ chối symlink. Bản đã cài ghi `process_start`,
`server_ready`, cả trạng thái ABC/VNInput và hai nhịp cách nhau khoảng 61 giây
(09:02:56 / 09:03:57 giờ máy), PID 66732; tuổi mẫu ở nhịp thứ hai khoảng 1 giây.
Đã chạy collector tạo snapshot cục bộ. Đây là xác minh logging hoạt động,
không phải bằng chứng lỗi nguồn nhập gián đoạn đã được chữa hoàn toàn.

### Sửa tên kết nối ngày 2026-10-12

Ngày 2026-10-12, log `imklaunchagent` có lỗi từ chối giá trị
`InputMethodConnectionName`. Bundle cũ dùng `VNInput_InputMethod_Connection`.
Bundle mới dùng `vn.vninput.inputmethod.VNInput_Connection`, khớp bundle ID
cộng `_Connection`; kiểm thử bundle kiểm tra quan hệ này. Đây là sửa lỗi cấu
hình đã tìm được, chưa chứng minh loại trừ mọi trường hợp nguồn nhập bị xám.
Đã tái hiện log từ chối bằng `vninput-native-check` trước sửa. Sau cài bundle,
làm mới Launch Services/TIS và khởi động lại `imklaunchagent`, lần thử mới
(client PID 32260, 08:45:29 ngày 2026-10-12) không có lỗi từ chối kết nối.
Bài thử gõ bằng sự kiện tổng hợp vẫn thất bại (`tie61` thay vì `tiế`); kết quả
không được tính là nghiệm thu gõ end-to-end hay độ ổn định lâu dài.
Người dùng xác nhận lỗi từng xảy ra cả ở ô soạn thảo thường, và sau bản sửa
ngày 2026-10-12 đã chọn được VNInput và gõ được. Cửa sổ kiểm tra riêng qua
computer use vẫn nhận phím tự động thành literal; kết quả này chưa xác định
được đường giả lập có đi qua IMK đúng như phím người dùng hay không. Không
dùng nó để phủ nhận xác nhận gõ thủ công, cũng không coi là bài test đã đạt.
Chưa nghiệm thu tái diễn sau sleep/wake hoặc phiên sử dụng kéo dài.

Lần lỗi được người dùng xác nhận ngày 2026-10-12: 09:23:36–09:24:10 (+07),
ABC được chọn khoảng 35 giây. PID VNInput 66732 không đổi, heartbeat đều,
sample age không quá khoảng 1.02 giây, không có client failure. Trước chuyển
nguồn, secure input bật lúc 09:23:34 khi KétViewer Host đang focus; lúc ABC
được chọn trong KetPlus thì secure input đã tắt. System log vẫn có các lỗi
từ chối connection name sau bản sửa, nhưng bundle ID bị ẩn và không có lỗi
đó ngay trong khoảng chuyển ABC. Vì vậy chưa thể kết luận tên kết nối là
nguyên nhân duy nhất, hoặc quy trách nhiệm cho app đang focus. Cần đối chiếu
chuyển focus/giới hạn nguồn nhập của client khi tái hiện.
Tham khảo kinh nghiệm triển khai IMK của tác giả vChewing:
[NSConnection naming](https://github.com/ShikiSuen/ShikiSuen/blob/main/TechNotes/macOS_Input_Method_Development_Guidelines_2026/macOS_Input_Method_Development_Guidelines_2026-ENU.md#1-nsconnection-naming).

`vninput-input-source --status` hiện báo thêm `secureEventInputEnabled`,
`selectCapable`, `asciiCapable`. `enabled=true` chỉ phản ánh đăng ký TIS;
không đủ kết luận ứng dụng đích kết nối được IMKServer. Nếu nhập bảo mật đang
bật hoặc ô đích yêu cầu ASCII, cần kiểm tra lại ở ô soạn thảo bình thường.
Không tự vô hiệu hoá secure input hay ép chọn bộ gõ trong ô mật khẩu.

### Tái diễn ngày 2026-10-29

Ảnh báo lỗi có mốc 11:03:23 (+07). Log ghi ABC từ 10:58:04.210 tới
11:03:27.625 (khoảng 5 phút 23 giây), qua Chrome, Slack và KetPlus.
Secure Input bật lúc đầu, nhưng đã tắt lúc 10:58:16; các lần bật ngắn tiếp
theo kết thúc lúc 10:59:06 và 11:02:46. Tại mốc ảnh, mẫu gần nhất ghi Secure
Input tắt. PID VNInput 763 không đổi, heartbeat đều, tuổi mẫu khoảng 1 giây,
không có client failure. Không thấy lỗi từ chối kết nối IMK trong khoảng này.
Snapshot trước thay đổi được lưu tại
`~/Library/Logs/VNInput/incident-20261029-110633-354772`.

Như vậy lỗi chưa được khắc phục hoàn toàn bởi sửa tên kết nối. Chưa chứng
minh được ai giới hạn nguồn nhập, hoặc giới hạn có bị giữ lại sau Secure
Input hay không. Bản bổ sung lấy mẫu 1 giây, PID gợi ý và log availability
là công cụ điều tra; không tính là xác minh đã sửa lỗi gián đoạn.

Xác minh bản log ngày 2026-10-29: 5/5 bài test native/core đạt (cấu hình
`VNINPUT_BUILD_SETTINGS=OFF`, không chạy test UI Qt). Đã build Release,
cài native bundle và xác minh chữ ký; PID mới 49062 được chọn ở chế độ VNI.
`availability.jsonl` có heartbeat lúc 11:12:09 và 11:13:09 (+07), tuổi mẫu
dưới 1 giây, client failure 0; quyền file 0600. Collector thu cả hai bộ log
và vẫn hoàn tất với ghi chú rõ ràng khi CLI trạng thái không tồn tại.
Các kiểm tra này xác nhận công cụ theo dõi hoạt động, chưa nghiệm thu gõ
thủ công/Terminal hoặc xác minh loại trừ lỗi xám tái diễn.

### Bắt được lúc đang xám ngày 2026-11-02

Người dùng báo lỗi đang xảy ra lúc khoảng 12:43 (+07). Log và registry đọc
trực tiếp ghi Secure Input bật, PID gợi ý 5256 là Chrome; VNInput PID 843
vẫn chạy, heartbeat đều, tuổi mẫu khoảng 1 giây, client failure 0. Không
thấy lỗi từ chối kết nối IMK trong cửa sổ kiểm tra. Timeline:

- 12:42:33.585: Secure Input bật, nguồn chuyển từ VNInput sang ABC trong Chrome.
- 12:42:34–12:44:06: focus chuyển sang KetPlus, Secure Input vẫn bật và PID
  gợi ý vẫn là Chrome, không đi theo app đang focus.
- 12:44:17.740: Chrome được đưa lên trước.
- 12:44:18.087: Secure Input tắt, PID gợi ý trở về 0, vẫn đang ABC.
- Sau đó CLI chọn lại VNInput trả về thành công, nguồn được chọn; người dùng
  xác nhận đã gõ tiếng Việt trong KetPlus. PID VNInput vẫn là 843.

Không restart/cài lại VNInput, không tắt Secure Input bằng API và không thoát
Chrome trong lần kiểm tra. Người dùng cho biết không thấy ô mật khẩu/hộp
thoại nào trong Chrome. Không suy ra một ô mật khẩu đã được dùng chỉ từ cờ
Secure Input. Bằng chứng lần này phù hợp với khóa nhập bị giữ ở phía client;
PID gợi ý và việc nhả khóa sau khi focus Chrome khiến Chrome là nghi phạm
mạnh, nhưng chưa chứng minh tất cả các lần xám trước đó có cùng nguyên nhân.

Bản Chrome cài trên đĩa là 156.0.8078.76, nhưng PID 5256 đang chạy nạp
framework 156.0.8078.48 (bản cập nhật chờ relaunch; xác minh lại lúc 14:20
bằng `lsof`). Báo cáo tái hiện của tác giả trên
[ego-lite #593](https://github.com/citrolabs/ego-lite/issues/593) ghi nhận
cùng hiện tượng trên Chrome 156.0.8078.73, liên hệ với feature
`RWHVMacHasFocusReturnsFalseForNonKeyWindow`. Báo cáo ghi việc tắt feature
giúp ego-lite nhả Secure Input khi mất focus. Đây là đối chứng bên ngoài,
chưa kiểm chứng workaround hay trạng thái bản vá trên Chrome của máy này.
[Apple TN2150](https://developer.apple.com/library/archive/technotes/tn2150/_index.html)
yêu cầu app bật Secure Input phải nhả khi không còn cần hoặc mất focus.
Không sửa VNInput để vượt qua khóa bảo mật này.

Đã giữ log trước can thiệp ở
`~/Library/Logs/VNInput/incident-20261102-124343-884373`; snapshot tiếp theo
có trạng thái TIS ở `incident-20261102-124431-028552`, sau chọn lại ở
`incident-20261102-124535-238647`. CLI trong build/stage đã bị xóa trước
lượt này; đã build lại CLI ở build/dev để lấy trạng thái/chọn nguồn. Không
thay engine hay cài bản IME mới; không chạy lại test suite vì không sửa code.
Gõ KetPlus thông thường được người dùng nghiệm thu; KetPlus Terminal và độ
ổn định dài hạn vẫn chưa được nghiệm thu.

### Tái diễn chiều 2026-11-02

Log availability ghi thêm ba lần cùng mẫu với ca 12:43 (giờ +07):

| Secure Input bật (Chrome focus) | Nguồn sang ABC | Secure Input tắt | VNInput chọn lại |
| --- | --- | --- | --- |
| 13:59:46 | cùng mẫu | 13:59:54, ngay khi focus lại Chrome | 14:01:05 |
| 14:12:26.025 | 14:12:26.04 | 14:13:45.156, 0,4 s sau khi focus lại Chrome | 14:15:09 |
| 14:16:07.641 | 14:16:07.664 | 14:16:13.158, 53 ms sau khi controller 460 bị hủy, Chrome vẫn focus | 14:16:24 |

Ở cả ba lần, PID gợi ý là Chrome 5256. Khi rời Chrome sang KetPlus, Secure
Input vẫn bật và gợi ý vẫn là Chrome. VNInput PID 843 không đổi, heartbeat
đều, client failure 0. KetPlus (PID 97228) có bật Secure Input ngắn lúc
13:57:30–13:57:33 và 14:16:56–14:17:01; khi đó VNInput vẫn được chọn và
không bị ép sang ABC.

Source Chromium (`ui/base/cocoa/secure_password_input.mm`, nhánh main) cho
thấy `SetPasswordInputEnabled(true)` vừa gọi `EnableSecureEventInput()`, vừa
đặt `kTSMDocumentEnabledInputSourcesPropertyTag` bằng
`TISCreateASCIICapableInputSourceList()`. Điều này giải thích VNInput (không
ASCII-capable) bị xám và nguồn bị ép sang ABC khoảng 20 ms sau khi cờ bật.
Bug upstream [567613584](https://issues.chromium.org/issues/567613584) (577708579
bị đóng là duplicate) vẫn mở theo các báo cáo bên ngoài: từ M156, `HasFocus()`
trả false cho cửa sổ không phải key window, nên `SetActive(false)` bỏ qua
`SetTextInputActive(false)` và enabler mật khẩu bị giữ khi Chrome xuống nền.
Theo [tugime #79](https://github.com/miyaoka/tugime/pull/79), lỗi cũng gặp trên
Edge 157+. Workaround theo các báo cáo: đóng tab đang giữ ô mật khẩu, thoát
hẳn Chrome, hoặc chạy lại Chrome với
`--disable-features=RWHVMacHasFocusReturnsFalseForNonKeyWindow`. Khi máy còn
Chrome headless của automation, `open -a` chỉ kích hoạt instance đó và bỏ
qua cờ; phải dùng `open -n -a "Google Chrome" --args --disable-features=...`
sau khi thoát Chrome thường. Chưa kiểm
chứng bản Chrome nào đã sửa; relaunch lên 156.0.8078.76 không được xem là bản
vá vì báo cáo gốc tái hiện được trên .73.

Kết luận tạm: lỗi xám ngày 2026-11-02 nằm ở client Chrome, không phải VNInput
mất kết nối. Không sửa VNInput theo hướng tắt Secure Input của app khác, giả
khai báo ASCII-capable hay tự chuyển nguồn. Log controller không ghi app của
từng session, nên chưa xác định được trang/tab Chrome đã kích hoạt chế độ mật
khẩu. Snapshot lần 14:13: `incident-20261102-141330-337890`.

Lần 14:44:34 cùng mẫu (snapshot `incident-20261102-144723-659481`): Chrome
5256 giữ Secure Input khi người dùng ở KetPlus; nhả lúc 14:48:23 khi thoát
Chrome. Sau đó Chrome chạy lại với cờ trên (PID 49475, framework
156.0.8078.76). Kết quả 14:50–14:54:

- Khi rời Chrome, cờ đã nhả ngay: 14:51:24.336 sang KetPlus Terminal thì
  Secure Input tắt, VNInput tự được chọn lại lúc 14:51:24.379.
- Trong Chrome vẫn xám: Chrome bật chế độ mật khẩu 7 lần trong 14:51:05–14:52:33,
  mỗi lần nguồn bị ép sang ABC. Khi Chrome tắt chế độ này mà vẫn ở Chrome,
  nguồn vẫn ở ABC cho tới khi người dùng chọn lại hoặc chuyển app.
- Người dùng báo cờ không chặn được hiện tượng xám, rồi xác nhận lúc đó đang
  mở trang nhập secret (password) và không dùng extension. Xám khi ô password
  đang focus là hành vi có chủ đích của Chrome/macOS: chỉ cho nguồn
  ASCII-capable vào ô mật khẩu. Không coi đây là lỗi VNInput.
- 14:53:35–14:56:19: không có lần bật Secure Input nào, VNInput được chọn suốt,
  kể cả khi ở Chrome hơn 1 phút.

15:50–15:51: theo yêu cầu người dùng, đã tắt mọi Chrome (bản có UI và các bản
headless của automation, vì link bị chuyển vào instance headless) rồi mở lại
một Chrome kèm cờ (PID 88420). Log 14:49:55–16:50 ghi 14 lần Secure Input bật,
các lần do Chrome dài nhất 8,3 s; không lần nào Chrome giữ Secure Input khi app
khác đang focus. Lần dài 398 s từ `com.apple.loginwindow` là màn hình khóa.

Kết luận: lỗi cần xử lý là Chrome giữ chế độ mật khẩu sau khi mất focus
(bug Chromium nói trên), làm VNInput xám ở mọi app. Cờ đã xử lý được phần này
trong phiên thử, nhưng sẽ mất khi Chrome khởi động lại không kèm cờ. Chưa xác
định khi rời ô password mà vẫn ở Chrome, nguồn ABC tự trả về VNInput hay do
người dùng chọn lại.

### Ô mật khẩu: nhãn ASCII-capable và gõ thẳng (2026-12-04)

Quyết định của người dùng ngày 2026-12-04, thay cho ghi chú "không khai báo
ASCII-capable" ở trên: VNInput không cần gõ tiếng Việt ở bất kỳ đâu Secure
Input đang bật, kể cả Terminal với Secure Keyboard Entry.

- `tsInputMethodCharacterRepertoireKey` đổi từ `vi` sang `Latn`. Thử bằng
  bundle tạm đăng ký qua `TISRegisterInputSource`: `Latn` hoặc bỏ hẳn khoá cho
  `asciiCapable=1`, còn `vi` (không phải mã chữ viết ISO 15924) cho 0. Bộ gõ
  tiếng Việt của Apple cũng khai `Latn` và có nhãn này.
- Khi `IsSecureEventInputEnabled()` bật, controller kết thúc từ đang gõ rồi
  trả mọi phím về client nguyên vẹn, kể cả phím tắt chuyển V/E. Nhãn vì vậy
  đúng với hành vi: trong ô mật khẩu VNInput gõ như bàn phím ABC.
- Hệ quả: ở app chỉ bật Secure Input mà không giới hạn nguồn (Terminal với
  Secure Keyboard Entry), VNInput vẫn được chọn nhưng gõ ra chữ không dấu.
- `source_restore.mm` xử lý lúc client vẫn ép sang nguồn khác: ghi
  nhớ lần VNInput mất chọn đúng lúc Secure Input bật và gọi
  `TISSelectInputSource` một lần khi Secure Input đã tắt. Không chọn lại nếu
  người dùng đã tự đổi nguồn. Log ghi `source_restore` với `reason` là
  `pending`, `selected` hoặc `rejected`.

Đo sau khi cài (2026-12-04, Chrome 158.0.8127.108, bản build từ `main`):

- `--status` báo `asciiCapable: true` và VNInput có trong
  `TISCreateASCIICapableInputSourceList()`.
- Ô mật khẩu Chrome vẫn ép sang ABC, kể cả Chrome mới mở bằng hồ sơ tạm. Nhãn
  ASCII-capable vì vậy chưa đủ để ở lại trong ô mật khẩu.
- Cửa sổ thử gọi đúng hai lệnh của Chromium trên TSM document đang active:
  chỉ đặt `kTSMDocumentEnabledInputSourcesPropertyTag` (danh sách có VNInput)
  thì VNInput ở lại; chỉ bật Secure Input cũng ở lại; có cả hai thì bị ép
  sang ABC. Trong cùng điều kiện, `VietnameseIM.VietnameseVNI` của Apple ở lại.
- Đã thử khai báo VNInput kiểu input mode (`ComponentInputModeDict`, một mode
  `smUnicode` như của Apple) trên bản thật: cài, bật và chọn được, mode có
  `asciiCapable=1`, nhưng cửa sổ thử vẫn bị ép sang ABC. Đã hoàn lại khai báo
  không có mode. Khác biệt còn lại với bộ gõ Apple là nó nằm trong
  `/System/Library/Input Methods` và chạy dạng app extension
  (`VIM_Extension.appex`); chưa có cách nào đã kiểm chứng để bộ gõ bên thứ ba
  ở lại trong ô mật khẩu của Chrome.
- Lớp dự phòng hoạt động: log ghi `source_restore` `pending` rồi `selected`,
  VNInput được chọn lại trong khoảng 0,3 giây sau khi Secure Input tắt.

Test tự động: 5/5 đạt (cấu hình `VNINPUT_BUILD_SETTINGS=OFF`), gồm test gõ
thẳng khi Secure Input bật, logic chọn lại và giá trị khoá trong bundle.

## Build và cài riêng adapter

```sh
cmake --preset release
cmake --build --preset release --target vninput-input-method vninput-input-source
cmake --install build/release --prefix build/native-stage --component macos-ime
build/native-stage/bin/vninput-input-source --disable
# Lệnh trên chuyển sang bàn phím ASCII nếu VNInput đang được chọn.
# Dừng đúng tiến trình VNInput đang chạy trước khi thay bundle.
python3 scripts/install-macos.py --stage build/native-stage --input-method-only
```

Installer sao lưu bundle cũ vào `~/Library/Application Support/VNInput/Backups/`,
đăng ký và bật nguồn nhập mới, không tự chọn VNInput. `--input-method-only` không
thay ứng dụng Settings. Chọn VNInput trong menu nguồn nhập hoặc chạy
`build/native-stage/bin/vninput-input-source --select` để dùng bản đã cài.
`--select-ascii` chuyển về bàn phím ASCII; `--disable` đồng thời tắt VNInput.

## Gạch chân composition

Ngày 2026-10-03: Với editor trả về vị trí chọn và đoạn chữ đã nhập, adapter
chèn chữ dưới dạng text thường và thay đúng đoạn chữ của từ hiện tại bằng
`insertText:replacementRange:`. Nó kiểm tra lại vị trí lẫn nội dung trước mỗi
lần thay; nếu editor, Undo hay con trỏ làm chữ thay đổi, adapter bỏ quyền sở
hữu đoạn đó và bắt đầu từ mới. Không dùng Backspace giả lập. Với editor không
truy cập được tài liệu, adapter vẫn dùng `setMarkedText:` như trước; gạch chân
có thể còn xuất hiện ở các editor ấy.

Ngày 2026-11-11: KetPlus Terminal không còn ngoại lệ theo bundle ID. Từ bản có
ketvietlab/ketplus#532, `TerminalView` báo phần chữ gõ từ lần cuối con trỏ shell
di chuyển (mũi tên, Tab, Enter, click, dán) làm chữ trước con trỏ, và đổi một lần
`insertText:replacementRange:` thành Backspace rồi chữ mới gửi xuống PTY. Vì vậy
adapter dùng luồng thay chữ như với editor: zsh thấy từng chữ ngay khi gõ, gợi ý
và Tab hoàn thành đúng. Bản KetPlus Terminal cũ hơn chưa thay được chữ đã gửi;
hãy cập nhật terminal trước khi dùng bản VNInput này.

Kiểm thử mock IMK bao gồm Telex/VNI, Backspace, Esc, selection, đổi client,
đổi con trỏ, thay nội dung bên ngoài và fallback. Bài kiểm tra `vninput-qt-bridge`
chạy với QNSView thật trên desktop: Telex/VNI ra `tiếng`, không phát preedit hay
gọi `setMarkedText:`. Đây là kiểm tra giao tiếp Qt, chưa chứng minh Chrome qua
thao tác IME end-to-end. Mỗi lần sửa trực tiếp có thể thành một bước Undo riêng
tuỳ editor; cần xác nhận trải nghiệm Undo trong ứng dụng đích.

Bản cũ gửi `NSUnderlineStyleNone` cùng màu trong suốt nhưng Chrome vẫn vẽ nét
liền trong composition: Chromium chuyển style 0 thành nét mảnh; Blink coi màu
transparent là dùng màu chữ. Nếu bỏ underline attributes, Blink lại tự thêm
gạch chân mặc định. Vì vậy cách sửa hiện tại tránh composition khi có thể.

Nguồn đối chiếu (nhánh main, đọc ngày 2026-10-02):
- [Chromium ExtractUnderlines](https://github.com/chromium/chromium/blob/main/content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm).
- [Blink UseTextColor](https://github.com/chromium/chromium/blob/main/third_party/blink/renderer/core/editing/markers/styleable_marker.cc).
- [Blink fallback composition](https://github.com/chromium/chromium/blob/main/third_party/blink/renderer/core/editing/ime/input_method_controller.cc).

Chưa xác minh trực tiếp Chrome bằng thao tác IME end-to-end trong lượt này.

## Icon menu nguồn nhập

`tsInputMethodIconFileKey` trỏ đến `vninput-input-source.pdf`, một biểu tượng V dạng
vector có MediaBox **16 × 16 point**. `TISIconIsTemplate=true` cho phép hệ thống
tô màu theo giao diện. Tái tạo asset bằng
`python3 scripts/generate-input-source-icon.py`; không cần thư viện ngoài.
Logo ứng dụng `vninput-logo.png` vẫn được dùng cho `CFBundleIconFile` và Qt.

Lỗi ngày 2026-09-30: menu nguồn nhập từng dùng trực tiếp logo **1254 × 1254 px
ở 72 DPI**. AppKit đọc thành **1254 × 1254 point**, làm dòng VNInput kéo dài hơn
màn hình. Kích thước logic của ảnh menu phải được kiểm tra độc lập với logo app.

`ctest --preset dev` chạy kiểm tra `macos_bundle` trên bundle vừa build: nạp icon
bằng AppKit, giới hạn mỗi chiều tối đa 18 point và kiểm tra icon không làm menu
native cao thêm. Với bản sửa, menu một dòng cao 34 point cả khi có và không có
icon. Bản cũ bị bài kiểm tra từ chối ở kích thước 1254 point.

Sau cài đặt, `vninput-input-source --status` đọc đường dẫn icon và kích thước point
từ đăng ký TIS của macOS, không chỉ từ file build. Lần sửa này đã xác minh nguồn
nhập đã cài dùng icon mới 16 × 16 point, chữ ký hợp lệ và 5/5 bài kiểm tra đạt.
Đây là kết quả trước khi đổi thương hiệu. Ngày 2026-10-01, mã nguồn, bundle ID
và đường dẫn cấu hình đã đổi sang VNInput; build sạch và 5/5 kiểm thử đạt với
tên mới. Bản cài đang chạy trên máy không được thay thế trong bước đổi tên mã
nguồn. Bộ cài mới sử dụng `~/Library/Input Methods/VNInput.app` và cấu hình
`~/Library/Preferences/VNInput/VNInput/settings.json`.

System Settings đang mở có thể tiếp tục giữ icon cũ trong bộ nhớ, ngay cả khi
TIS đã trỏ đến asset mới. Ngày 2026-09-30 đã tái hiện dòng VNInput quá cao trong
Keyboard → Input Sources, thoát hẳn System Settings bằng Cmd+Q rồi mở lại và
kiểm tra trực tiếp: icon V, tên VNInput và vùng chọn màu xanh đều gọn trong một
dòng bình thường. Chỉ đóng/mở hộp thoại Input Sources chưa chắc xoá cache này.
Không cần cài lại hay đăng xuất cho trường hợp đã kiểm chứng này.

Tham khảo cấu hình bundle:
[Apple InputMethodKit](https://developer.apple.com/documentation/inputmethodkit/imkserver/init%28name%3Abundleidentifier%3A%29).
