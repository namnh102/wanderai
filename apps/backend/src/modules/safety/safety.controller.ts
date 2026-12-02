import {
  Body,
  Controller,
  Delete,
  Get,
  HttpCode,
  HttpStatus,
  Param,
  ParseUUIDPipe,
  Post,
  UseGuards,
} from '@nestjs/common';
import { ApiBearerAuth, ApiOperation, ApiTags } from '@nestjs/swagger';
import { CurrentUser } from '../../common/decorators/current-user.decorator';
import { JwtAuthGuard } from '../../common/guards/jwt-auth.guard';
import {
  CreateEmergencyEventDto,
  CreateSafetyCheckinDto,
  CreateSafetyContactDto,
  LinkSafetyContactDto,
} from './dto/safety.dto';
import { SafetyService } from './safety.service';

@ApiTags('Safety (WP-SAFE-01 & Trusted Alert Flow)')
@UseGuards(JwtAuthGuard)
@ApiBearerAuth()
@Controller('safety')
export class SafetyController {
  constructor(private readonly safetyService: SafetyService) {}

  @Get('contacts')
  @ApiOperation({ summary: 'Danh sách người liên hệ tin cậy (tối đa 3) kèm trạng thái liên kết' })
  listContacts(@CurrentUser() user: { id: string }) {
    return this.safetyService.listContacts(user.id);
  }

  @Get('incoming-links')
  @ApiOperation({ summary: 'Danh sách lời mời liên kết liên hệ tin cậy gửi tới tài khoản hiện tại' })
  listIncomingLinks(@CurrentUser() user: { id: string }) {
    return this.safetyService.listIncomingLinks(user.id);
  }

  @Post('contacts')
  @ApiOperation({ summary: 'Thêm người liên hệ tin cậy (giới hạn tối đa 3, hỗ trợ liên kết tài khoản)' })
  createContact(
    @CurrentUser() user: { id: string },
    @Body() dto: CreateSafetyContactDto,
  ) {
    return this.safetyService.createContact(user.id, dto);
  }

  @Post('contacts/:id/link')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'Gửi yêu cầu liên kết tài khoản GoMate cho người liên hệ tin cậy' })
  linkContactAccount(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
    @Body() dto: LinkSafetyContactDto,
  ) {
    return this.safetyService.linkContactAccount(user.id, id, dto);
  }

  @Post('contacts/:id/accept')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'Tài khoản B đồng ý nhận cảnh báo an toàn từ A' })
  acceptContactLink(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
  ) {
    return this.safetyService.acceptContactLink(user.id, id);
  }

  @Post('contacts/:id/decline')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'Tài khoản B từ chối yêu cầu liên kết nhận cảnh báo' })
  declineContactLink(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
  ) {
    return this.safetyService.declineContactLink(user.id, id);
  }

  @Post('contacts/:id/revoke')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'A hoặc B thu hồi liên kết liên hệ tin cậy' })
  revokeContactLink(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
  ) {
    return this.safetyService.revokeContactLink(user.id, id);
  }

  @Delete('contacts/:id')
  @ApiOperation({ summary: 'Xóa người liên hệ tin cậy thuộc tài khoản hiện tại' })
  deleteContact(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
  ) {
    return this.safetyService.deleteContact(user.id, id);
  }

  @Get('checkins')
  @ApiOperation({ summary: 'Lịch sử check-in an toàn cá nhân' })
  listCheckins(@CurrentUser() user: { id: string }) {
    return this.safetyService.listCheckins(user.id);
  }

  @Post('checkins')
  @ApiOperation({ summary: 'Ghi nhận một check-in an toàn lên máy chủ' })
  createCheckin(
    @CurrentUser() user: { id: string },
    @Body() dto: CreateSafetyCheckinDto,
  ) {
    return this.safetyService.createCheckin(user.id, dto);
  }

  @Get('emergency-events')
  @ApiOperation({ summary: 'Danh sách sự kiện khẩn cấp / kiểm thử kèm 3 mốc gửi nhận' })
  listEmergencyEvents(@CurrentUser() user: { id: string }) {
    return this.safetyService.listEmergencyEvents(user.id);
  }

  @Get('emergency-events/:id')
  @ApiOperation({ summary: 'Chi tiết sự kiện khẩn cấp và 3 mốc trạng thái theo eventId' })
  getEmergencyEventById(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
  ) {
    return this.safetyService.getEmergencyEventById(user.id, id);
  }

  @Post('emergency-events')
  @ApiOperation({
    summary: 'Ghi nhận sự kiện SOS / kiểm thử an toàn (hỗ trợ metadata isSandbox và phát cảnh báo tới liên hệ đã đồng ý)',
  })
  createEmergencyEvent(
    @CurrentUser() user: { id: string },
    @Body() dto: CreateEmergencyEventDto,
  ) {
    return this.safetyService.createEmergencyEvent(user.id, dto);
  }

  @Post('emergency-events/:id/resend')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'Gửi lại cùng một sự kiện khẩn cấp (giữ nguyên eventId, không tạo trùng)' })
  resendEmergencyEvent(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
  ) {
    return this.safetyService.resendEmergencyEvent(user.id, id);
  }

  @Get('alerts')
  @ApiOperation({ summary: 'Danh sách cảnh báo SOS gửi tới tài khoản liên hệ tin cậy hiện tại' })
  listIncomingAlerts(@CurrentUser() user: { id: string }) {
    return this.safetyService.listIncomingAlerts(user.id);
  }

  @Post('emergency-events/:id/displayed')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'Mốc 2: Thiết bị của người liên hệ tin cậy B xác nhận đã hiển thị cảnh báo' })
  markAlertDisplayed(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
  ) {
    return this.safetyService.markAlertDisplayed(user.id, id);
  }

  @Post('emergency-events/:id/acknowledge')
  @HttpCode(HttpStatus.OK)
  @ApiOperation({ summary: 'Mốc 3: Người liên hệ tin cậy B bấm xác nhận đã xem cảnh báo' })
  acknowledgeAlert(
    @CurrentUser() user: { id: string },
    @Param('id', new ParseUUIDPipe()) id: string,
  ) {
    return this.safetyService.acknowledgeAlert(user.id, id);
  }
}
